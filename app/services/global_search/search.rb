# frozen_string_literal: true

module GlobalSearch
  # Installation-wide search for anonymous visitors and signed-in users alike.
  class Search
    PAGE_SIZE = 20
    MAX_PAGE = 100
    TIMEOUT_MS = 2000
    Page = Data.define(:hits, :page, :next_page)
    # record is the public destination. source is the actual matching row,
    # which may be a PersonName or Address owned by that destination.
    Hit = Data.define(:result_type, :record, :source_type, :source, :score)
    class TimedOut < StandardError; end
    class UnavailableEvidence < StandardError; end

    # @param text [String] Free text, without operators.
    # @param page [Integer] One-based page number.
    # @param filter [String, nil] A key from Ranking#filters, or nil for all destinations.
    # @return [Page] Ordered hits and a next page number, nil at the end or depth limit.
    # @raise [Terms::Invalid] for invalid text or page
    # @raise [TimedOut] if PostgreSQL cancels a statement due to the time limit
    # @raise [UnavailableEvidence] if a winner disappeared or lost public access
    def self.call(text, page: 1, filter: nil)
      new(page, filter:).call(text)
    end

    def initialize(page, filter: nil)
      raise Terms::Invalid, "Expected page 1 to #{MAX_PAGE}" unless page.is_a?(Integer) && page.between?(1, MAX_PAGE)

      @page = page
      @ranking = Ranking.new(filter:)
    end

    def call(text)
      with_timeout do
        query = Terms.compile(text)
        rows = @ranking.winners(query, offset: (@page - 1) * PAGE_SIZE, limit: PAGE_SIZE + 1)
        build_page(rows)
      end
    rescue ActiveRecord::QueryCanceled => e
      raise unless e.cause.is_a?(PG::QueryCanceled) && e.cause.message.include?('statement timeout')

      raise TimedOut, "Public search exceeded statement timeout (page #{@page}, #{text.length} characters)"
    end

    private

    def build_page(rows)
      following = @page + 1 if rows.size > PAGE_SIZE && @page < MAX_PAGE
      Page.new(hits(rows.take(PAGE_SIZE)), @page, following)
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

    # Only fetch child evidence belonging to the exact public destination.
    def children(rows)
      rows.reject { |row| row.source_type == row.result_type }.group_by(&:source_type).to_h do |type, group|
        model, owner = { 'address' => [Address, :building_id], 'person_name' => [PersonName, :person_id] }.fetch(type)
        keys = group.map { |row| [row.source_id, row.result_id] }
        [type, model.where([:id, owner] => keys).index_by(&:id)]
      end
    end
  end
end
