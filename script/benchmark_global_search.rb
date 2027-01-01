# frozen_string_literal: true

# bin/rails runner script/benchmark_global_search.rb
# Set SEARCH_USER_ID to an existing local account to exercise its permissions.
# Set EXPLAIN=1 to print PostgreSQL plans. Run on local data without concurrent
# edits so the reference and the measured service see the same evidence.
require 'benchmark'

# Compare first, middle and last pages with an exhaustive ranking. Count
# and check results outside the timed runs. Disable the Rails query cache.
class GlobalSearchBenchmark
  QUERIES = ['Dai Dra', 'Daisy Drake', 'Drake teachers', '319 E State St', 'School teachers', 'blacksmith',
             'Smith', 'John', 'Ithaca', 'St', 'New York'].freeze
  RUNS = 7
  PAGE_SIZE = GlobalSearch::Search::PAGE_SIZE

  def run
    @user = User.find(Integer(ENV.fetch('SEARCH_USER_ID'), 10)) if ENV.key?('SEARCH_USER_ID')
    Setting.load
    ApplicationRecord.uncached do
      cases = QUERIES.flat_map { |text| check(text) }
      report(measure(cases))
    end
  ensure
    Setting.unload
  end

  private

  Sample = Data.define(:text, :page, :total, :partial)

  def report(samples)
    puts 'Query | Destinations | Page | Ranking SQL median ms | Rails median ms | Rails max ms'
    samples.each do |sample, runs|
      sql, total = runs.transpose.map(&:sort)
      puts [sample.text, sample.total, sample.page, sql[RUNS / 2], total[RUNS / 2], total.last].join(' | ')
    end
  end

  def measure(cases)
    random = Random.new(726)
    samples = cases.to_h { |sample| [sample, []] }
    RUNS.times do
      cases.shuffle(random:).each { |sample| samples.fetch(sample) << timings(sample) }
    end
    samples
  end

  def timings(sample)
    durations = []
    capture = ->(event) { durations << event.duration if event.payload[:sql].include?('WITH matches AS NOT MATERIALIZED') }
    elapsed = ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
      Benchmark.realtime { search_page(sample) }
    end
    # An exact miss can trigger a second ranking query for partial names.
    raise "No ranking SQL observed for #{sample.text}" if durations.empty?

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
    total = rows.empty? ? 0 : rows.first.last
    last = [total.ceildiv(PAGE_SIZE), 1].max
    pages = [1, last.ceildiv(2), last].uniq
    (pages | [2]).each { |page| check_page(Sample.new(text, page, total, partial), rows) }
    puts "#{text}: ranking verified"
    pages.map { |page| Sample.new(text, page, total, partial) }
  end

  # Only the first page chooses a mode automatically. Follow the same
  # partial-name pagination links that the results page offers.
  def search_page(sample)
    GlobalSearch::Search.call(sample.text, user: @user, page: sample.page,
                              partial_names: sample.partial && sample.page != 1)
  end

  def check_page(sample, rows)
    result = search_page(sample)
    expected = rows.select { |row| row[5] == sample.page }.map { |row| row.take(5) }
    actual = result.hits.map { |hit| identity_and_score(hit) }
    raise "Wrong search mode for #{sample}" unless result.partial_names == sample.partial
    raise "Ranking differs for #{sample}" unless actual == expected
    raise "Total differs for #{sample}" unless result.total == sample.total

    following = sample.page + 1 if sample.total > sample.page * PAGE_SIZE
    raise "Next page differs for #{sample}" unless result.next_page == following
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
  # the service’s DISTINCT ON query. Only transfer the pages being checked.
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
      ), numbered AS (
        SELECT result_type, result_id, source_type, source_id, score,
               row_number() OVER (ORDER BY score DESC, result_type, result_id) AS ordinal,
               count(*) OVER () AS total
        FROM ranked WHERE position = 1
      ), pages AS (
        SELECT *, (ordinal - 1) / #{PAGE_SIZE} + 1 AS page, (total - 1) / #{PAGE_SIZE} + 1 AS last_page
        FROM numbered
      )
      SELECT result_type, result_id, source_type, source_id, score, page, total
      FROM pages WHERE page IN (1, 2, (last_page + 1) / 2, last_page) ORDER BY ordinal
    SQL
  end
end

ActiveRecord::Base.logger = nil
GlobalSearchBenchmark.new.run
