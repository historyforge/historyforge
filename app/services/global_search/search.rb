# frozen_string_literal: true

module GlobalSearch
  # Search within the selected locality and the visitor’s read permissions.
  class Search
    PAGE_SIZE = 20
    MAX_PAGE = 100
    TIMEOUT_MS = 2000
    # options holds the available interpretations for keyword results.
    # selected is the applied interpretation on a structured page only.
    Page = Data.define(:hits, :page, :next_page, :partial_names, :suggestions, :options, :selected, :photos)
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
    # @return [Page] Ordered hits and a next page number, nil at the end or depth limit.
    # @raise [Terms::Invalid] for invalid text or page
    # @raise [TimedOut] if PostgreSQL cancels a statement due to the time limit
    # @raise [UnavailableEvidence] if a winner disappeared or became inaccessible
    def self.call(text, user: nil, page: 1, filter: nil, partial_names: false, interpret: nil)
      new(page, user:, filter:).call(text, partial_names:, interpret:)
    end

    def initialize(page, user:, filter: nil)
      raise Terms::Invalid, "Expected page 1 to #{MAX_PAGE}" unless page.is_a?(Integer) && page.between?(1, MAX_PAGE)

      @page = page
      @ranking = Ranking.new(user:, filter:, locality_id: Current.locality_id)
      @filter = filter
    end

    def call(text, partial_names: false, interpret: nil)
      with_timeout do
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

      rows = window(matches.documents)
      build_page(rows, false).with(selected: choice)
    end

    def window(relation) = relation.offset((@page - 1) * PAGE_SIZE).limit(PAGE_SIZE + 1).to_a

    def record_page(choice, records)
      rows = window(records.order(:id))
      matches = rows.take(PAGE_SIZE).map { |row| Hit.new(@filter, row, @filter, row, nil) }
      Page.new(matches, @page, following(rows), false, [], [], choice, ResultPhotos.call(matches, @ranking.ability))
    end

    def search(text, terms, partial)
      names = NamePrefixes.parse(text, filter: @filter)
      raise Terms::Invalid, 'Enter a name with at least one part of three letters.' if partial && !names

      rows = partial ? winners(names.query, names) : winners(terms.query)
      return build_page(rows, partial) unless rows.empty? && @page == 1

      broaden(text, terms, names, partial)
    end

    # Only broaden a genuine first-page miss. A failed query or an exhausted
    # page is never a reason to change the meaning of the search.
    def broaden(text, terms, names, partial)
      if names && !partial
        rows = winners(names.query, names)
        return build_page(rows, true) if rows.any?
      end

      build_page([], partial, Suggestions.new(@ranking).call(text, terms))
    end

    def winners(query, names = nil)
      @ranking.winners(query, offset: (@page - 1) * PAGE_SIZE, limit: PAGE_SIZE + 1, names:)
    end

    def following(rows) = (@page + 1 if rows.size > PAGE_SIZE && @page < MAX_PAGE)

    def build_page(rows, partial, suggestions = [])
      matches = hits(rows.take(PAGE_SIZE))
      photos = ResultPhotos.call(matches, @ranking.ability)
      Page.new(matches, @page, following(rows), partial, suggestions, [], nil, photos)
    end

    # A savepoint isolates errors inside a caller transaction. Restore its
    # original setting on success too, since RELEASE retains SET LOCAL.
    def with_timeout
      ApplicationRecord.transaction(requires_new: true) do
        connection = ApplicationRecord.connection
        sql = "SELECT setting::int FROM pg_settings WHERE name = 'statement_timeout'"
        previous = connection.exec_query(sql).rows.sole.sole
        change = previous.zero? || previous > TIMEOUT_MS
        set_local_timeout(connection, TIMEOUT_MS) if change
        result = yield
        set_local_timeout(connection, previous) if change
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
