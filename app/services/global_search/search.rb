# frozen_string_literal: true

module GlobalSearch
  # Search within the selected locality and the visitor’s read permissions.
  class Search
    PAGE_SIZE = 20
    # PostgreSQL OFFSET accepts a signed 64-bit integer.
    MAX_OFFSET = (2**63) - 1
    TIMEOUT_MS = 2000
    # options holds the available interpretations for keyword results.
    # selected is the applied interpretation on a structured page only.
    Page = Data.define(:hits, :total, :page, :next_page, :partial_names, :suggestions, :options, :selected, :photos) do
      # @return [Integer] Number of pages with at least one matching destination.
      def total_pages = total.ceildiv(PAGE_SIZE)
    end

    # record is the authorized destination. source is the actual matching row,
    # which may be a PersonName or Address owned by that destination.
    # Structured rows have no relevance score.
    Hit = Data.define(:result_type, :record, :source_type, :source, :score)
    class TimedOut < StandardError; end
    class UnavailableEvidence < StandardError; end

    # @param text [String] Free text, without operators.
    # @param user [User, nil] Signed-in visitor, or nil for anonymous access.
    # @param page [Integer] One-based page number.
    # @param filter [String, nil] A key from Ranking#filters, or nil for all destinations.
    # @param partial_names [Boolean] Explicitly search name beginnings, including initials.
    # @param interpret [String, nil] Named reading for a specific authorized destination.
    # @return [Page] Ordered hits, exact destination count and a next page number, nil at the end.
    # @raise [Terms::Invalid] for invalid text or page
    # @raise [TimedOut] if PostgreSQL cancels a statement due to the time limit
    # @raise [UnavailableEvidence] if a winner disappeared or became inaccessible
    def self.call(text, user: nil, page: 1, filter: nil, partial_names: false, interpret: nil)
      new(page, user:, filter:).call(text, partial_names:, interpret:)
    end

    def initialize(page, user:, filter: nil)
      unless page.is_a?(Integer) && page.positive? && (page - 1) * PAGE_SIZE <= MAX_OFFSET
        raise Terms::Invalid, 'Choose a valid page.'
      end

      @page = page
      @ranking = Ranking.new(user:, filter:, locality_id: Current.locality_id)
      @filter = filter
    end

    def call(text, partial_names: false, interpret: nil)
      with_search_settings do
        page = resolve(text, partial_names, interpret)
        census = page.hits.map(&:record).grep(CensusRecord)
        ActiveRecord::Associations::Preloader.new(records: census, associations: :locality).call
        page
      end
    rescue ActiveRecord::QueryCanceled => e
      raise unless e.cause.is_a?(PG::QueryCanceled) && e.cause.message.include?('statement timeout')

      raise TimedOut, "Public search exceeded statement timeout (page #{@page}, #{text.length} characters)"
    end

    private

    def resolve(text, partial, key)
      terms = Terms.new(text)
      options = partial ? [] : Interpretations.new(text, @filter, @ranking).options
      return search(text, terms, partial).with(options:) unless key

      choice = options.find { |item| item.reading.key == key && item.type == @filter }
      raise Terms::Invalid, 'Choose an available interpretation.' unless choice

      structured(choice)
    end

    # Filter-only hits have no text relevance score. Stable IDs keep
    # pagination independent of the visitor's saved grid ordering.
    def structured(choice)
      return record_page(choice, choice.records(@ranking.scope(choice.type))) if choice.is_a?(CensusFilters)

      matches = ResourceMatches.new(choice, @ranking)
      return record_page(choice, matches.photographs) if choice.type == 'photograph'

      build_page(ResultWindow.new(matches.documents, @page), false).with(selected: choice)
    end

    # Direct census and photograph rows are their own evidence.
    def record_page(choice, records)
      window = ResultWindow.new(records.order(:id), @page)
      matches = window.rows.map { |row| Hit.new(@filter, row, @filter, row, nil) }
      page(matches, window.total, false).with(selected: choice)
    end

    def search(text, terms, partial)
      names = NamePrefixes.parse(text, filter: @filter)
      raise Terms::Invalid, 'Enter a name with at least one part of three letters.' if partial && !names

      window = partial ? winners(names.query, names) : winners(terms.query)
      return build_page(window, partial) unless @page == 1 && window.rows.empty?

      broaden(text, terms, names, partial)
    end

    # Only broaden a genuine first-page miss. A failed query or an exhausted
    # page is never a reason to change the meaning of the search.
    def broaden(text, terms, names, partial)
      if names && !partial
        window = winners(names.query, names)
        return build_page(window, true) if window.rows.any?
      end

      page([], 0, partial).with(suggestions: Suggestions.new(@ranking).call(text, terms))
    end

    def winners(query, names = nil)
      ResultWindow.new(@ranking.winners(query, names:), @page)
    end

    def build_page(window, partial)
      page(hits(window.rows), window.total, partial)
    end

    def page(matches, total, partial)
      following = @page + 1 if total > @page * PAGE_SIZE
      photos = ResultPhotos.call(matches, @ranking.ability)
      Page.new(matches, total, @page, following, partial, [], [], nil, photos)
    end

    # Compiling the many conditional access checks for spelling probes can
    # exhaust the statement budget before PostgreSQL examines a single match.
    # Rollback restores local settings on error. Restore them explicitly on
    # success too, since releasing a savepoint retains SET LOCAL.
    def with_search_settings
      ApplicationRecord.transaction(requires_new: true) do
        connection = ApplicationRecord.connection
        sql = "SELECT setting::int, current_setting('jit')::boolean FROM pg_settings WHERE name = 'statement_timeout'"
        timeout, jit = connection.exec_query(sql).rows.sole
        cap_timeout = timeout.zero? || timeout > TIMEOUT_MS
        set_local_timeout(connection, TIMEOUT_MS) if cap_timeout
        connection.execute('SET LOCAL jit = off') if jit
        result = yield
        connection.execute('SET LOCAL jit = on') if jit
        set_local_timeout(connection, timeout) if cap_timeout
        result
      end
    end

    # pg_settings reports statement_timeout in milliseconds, including zero for no limit.
    def set_local_timeout(connection, milliseconds)
      connection.exec_query("SELECT set_config('statement_timeout', $1, true)", 'Search timeout', [milliseconds.to_s])
    end

    def hits(rows)
      records = rows.group_by(&:result_type).to_h do |type, group|
        [type, @ranking.scope(type).where(id: group.map(&:result_id)).index_by(&:id)]
      end
      sources = children(rows)
      rows.map { |row| hit(row, records.fetch(row.result_type)[row.result_id], sources) }
    end

    def hit(row, record, sources)
      source = row.source_type == row.result_type ? record : sources.fetch(row.source_type)[row.source_id]
      unless record && source
        raise UnavailableEvidence, "Check #{row.source_type} #{row.source_id} for #{row.result_type} #{row.result_id}"
      end

      Hit.new(row.result_type, record, row.source_type, source, row.score)
    end

    # Only fetch child evidence belonging to the exact authorized destination.
    def children(rows)
      rows.reject { |row| row.source_type == row.result_type }.group_by(&:source_type).to_h do |type, group|
        model, owner = { 'address' => [Address, :building_id], 'person_name' => [PersonName, :person_id] }.fetch(type)
        keys = group.map { |row| [row.source_id, row.result_id] }
        [type, model.where([:id, owner] => keys).index_by(&:id)]
      end
    end
  end
end
