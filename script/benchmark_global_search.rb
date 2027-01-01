# frozen_string_literal: true

# bin/rails runner script/benchmark_global_search.rb
# Set SEARCH_USER_ID to an existing local account to exercise its permissions.
# Set EXPLAIN=1 to print PostgreSQL plans. Run on local data without concurrent
# edits so the reference and the measured service see the same evidence.
require 'benchmark'

# Compare the first page and a deep page with an exhaustive ranking. Count
# and check results outside the timed runs. Disable the Rails query cache.
class GlobalSearchBenchmark
  QUERIES = ['Dai Dra', 'Daisy Drake', 'Drake teachers', '319 E State St', 'School teachers', 'blacksmith',
             'Smith', 'John', 'Ithaca', 'St', 'New York'].freeze
  RUNS = 7
  PAGE_SIZE = GlobalSearch::Search::PAGE_SIZE
  LAST_PAGE = GlobalSearch::Search::MAX_PAGE

  def run
    @user = User.find(Integer(ENV.fetch('SEARCH_USER_ID'), 10)) if ENV.key?('SEARCH_USER_ID')
    Setting.load
    ApplicationRecord.uncached do
      counts = QUERIES.to_h { |text| [text, check(text)] }
      report(counts, measure)
    end
  ensure
    Setting.unload
  end

  private

  def report(counts, samples)
    puts 'Query | Destinations | Ranking SQL median ms | Rails median ms | Rails max ms'
    counts.each do |text, count|
      sql, total = samples.fetch(text).transpose.map(&:sort)
      puts [text, count, sql[RUNS / 2], total[RUNS / 2], total.last].join(' | ')
    end
  end

  def measure
    random = Random.new(726)
    samples = QUERIES.to_h { |text| [text, []] }
    RUNS.times do
      QUERIES.shuffle(random:).each { |text| samples.fetch(text) << timings(text) }
    end
    samples
  end

  def timings(text)
    durations = []
    capture = ->(event) { durations << event.duration if event.payload[:sql].include?('WITH matches AS NOT MATERIALIZED') }
    elapsed = ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
      Benchmark.realtime { GlobalSearch::Search.call(text, user: @user) }
    end
    # An exact miss can trigger a second ranking query for partial names.
    raise "No ranking SQL observed for #{text}" if durations.empty?

    [durations.sum.round(2), (elapsed * 1000).round(2)]
  end

  def explain(text, query, names)
    winners = GlobalSearch::Ranking.new(user: @user).winners(query, names:)
    statement = GlobalSearch::ResultWindow.new(winners, 1).relation.to_sql
    puts names ? "#{text} (partial names)" : text
    puts ApplicationRecord.connection.explain(statement, [], [:analyze, :buffers, 'TIMING OFF'])
  end

  def check(text)
    rows = reference(text)
    names = GlobalSearch::NamePrefixes.parse(text) if rows.empty?
    rows = reference(text, names) if names
    partial = !names.nil? && rows.any?
    [1, 2, LAST_PAGE].each { |page| check_page(text, rows, page, partial) }
    puts "#{text}: ranking verified"
    rows.empty? ? 0 : rows.first.last
  end

  # Only the first page chooses a mode automatically. Follow the same
  # partial-name pagination links that the results page offers.
  def search_page(text, page, partial)
    result = GlobalSearch::Search.call(text, user: @user, page:, partial_names: partial && page != 1)
    raise "Wrong search mode for #{text} on page #{page}" unless result.partial_names == partial

    result
  end

  def check_page(text, rows, page, partial)
    result = search_page(text, page, partial)
    actual = result.hits.map { |hit| identity_and_score(hit) }
    raise "Ranking differs for #{text} on page #{page}" unless actual == reference_page(rows, page)

    total = rows.empty? ? 0 : rows.first.last
    raise "Total differs for #{text} on page #{page}" unless result.total == total

    following = page + 1 if total > page * PAGE_SIZE && page < LAST_PAGE
    raise "Next page differs for #{text} on page #{page}" unless result.next_page == following
  end

  def reference_page(rows, page)
    rows.drop((page - 1) * PAGE_SIZE).take(PAGE_SIZE).map { |row| row.take(5) }
  end

  def identity_and_score(hit)
    [hit.result_type, hit.record.id, hit.source_type, hit.source.id, hit.score]
  end

  def matches(query, names)
    GlobalSearch::Ranking.new(user: @user).candidates(names).where('search_vector @@ ?::tsquery', query)
                         .select('result_type, result_id, source_type, source_id',
                                 Arel.sql('ts_rank_cd(search_vector, ?::tsquery) AS score', query))
  end

  # Score and group the entire visible set in one window, independent of
  # the service’s DISTINCT ON query. Only transfer the first 100 pages.
  def reference(text, names = nil)
    query = names ? names.query : GlobalSearch::Terms.compile(text)
    explain(text, query, names) if ENV['EXPLAIN'] == '1'
    exhaustive(matches(query, names))
  end

  def exhaustive(scope)
    ApplicationRecord.connection.select_rows(<<~SQL)
      WITH scores AS (#{scope.to_sql}), ranked AS (
        SELECT *, row_number() OVER (
          PARTITION BY result_type, result_id ORDER BY score DESC, source_type, source_id
        ) AS position FROM scores
      )
      SELECT result_type, result_id, source_type, source_id, score, count(*) OVER ()
      FROM ranked WHERE position = 1 ORDER BY score DESC, result_type, result_id LIMIT #{PAGE_SIZE * LAST_PAGE}
    SQL
  end
end

ActiveRecord::Base.logger = nil
GlobalSearchBenchmark.new.run
