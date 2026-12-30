# frozen_string_literal: true

# bin/rails runner script/benchmark_global_search.rb
# Set EXPLAIN=1 to print PostgreSQL plans. Run on local data without concurrent
# edits so the reference and the measured service see the same evidence.
require 'benchmark'

# Compare the first page and a deep page with an exhaustive ranking. Count
# and check results outside the timed runs. Disable the Rails query cache.
class GlobalSearchBenchmark
  QUERIES = ['Daisy Drake', 'Drake teachers', '319 E State St', 'School teachers',
             'Smith', 'John', 'Ithaca', 'St', 'New York'].freeze
  RUNS = 7
  PAGE_SIZE = GlobalSearch::Search::PAGE_SIZE
  LAST_PAGE = GlobalSearch::Search::MAX_PAGE

  def run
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
    capture = ->(event) { durations << event.duration if event.payload[:sql].start_with?('WITH matches AS') }
    elapsed = ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
      Benchmark.realtime { GlobalSearch::Search.call(text) }
    end
    [durations.sole.round(2), (elapsed * 1000).round(2)]
  end

  def explain(text)
    query = GlobalSearch::Terms.compile(text)
    statement = GlobalSearch::Ranking.new.winner_sql(query, offset: 0, limit: PAGE_SIZE + 1)
    puts text
    puts ApplicationRecord.connection.explain(statement, [], [:analyze, :buffers, 'TIMING OFF'])
  end

  def check(text)
    explain(text) if ENV['EXPLAIN'] == '1'
    rows = reference(text)
    [1, 2, LAST_PAGE].each { |page| check_page(text, rows, page) }
    puts "#{text}: ranking verified"
    rows.empty? ? 0 : rows.first.last
  end

  def check_page(text, rows, page)
    result = GlobalSearch::Search.call(text, page:)
    actual = result.hits.map { |hit| identity_and_score(hit) }
    expected = reference_page(rows, page)
    raise "Ranking differs for #{text} on page #{page}" unless actual == expected

    following = page + 1 if rows.size > page * PAGE_SIZE
    raise "Lookahead differs for #{text} on page #{page}" unless result.next_page == following
  end

  def reference_page(rows, page)
    rows.drop((page - 1) * PAGE_SIZE).take(PAGE_SIZE).map { |row| row.take(5) }
  end

  def identity_and_score(hit)
    [hit.result_type, hit.record.id, hit.source_type, hit.source.id, hit.score]
  end

  def matches(text)
    query = GlobalSearch::Terms.compile(text)
    GlobalSearch::Ranking.new.public_documents.where('search_vector @@ ?::tsquery', query)
                         .select('result_type, result_id, source_type, source_id',
                                 Arel.sql('ts_rank_cd(search_vector, ?::tsquery) AS score', query))
  end

  # Score and group the entire visible set in one window, independent of
  # the branch limits used in the service. Only transfer the first 100 pages.
  def reference(text)
    ApplicationRecord.connection.select_rows(<<~SQL)
      WITH scores AS (#{matches(text).to_sql}), ranked AS (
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
