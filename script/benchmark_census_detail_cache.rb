# frozen_string_literal: true

# On a disposable, schema-loaded local PostgreSQL test database with precompiled
# assets, run:
#   RAILS_ENV=test DATABASE_URL=postgresql:///historyforge_benchmark_test \
#     bin/rails runner --skip-executor script/benchmark_census_detail_cache.rb
# Set HF_BENCHMARK_REQUESTS to change the sample count per scenario (default 24).

require 'json'
require 'tmpdir'

class CensusDetailCacheBenchmark
  YEAR = 1940
  CACHE_HEADER = 'X-HistoryForge-Census-Cache'
  EVENTS = {
    'process_action.action_controller' => :action_ms,
    'render_template.action_view' => :template_ms,
    'render_layout.action_view' => :layout_ms,
    'sql.active_record' => :sql_ms
  }.freeze
  SCENARIOS = { uncached: nil, cold_miss: 'MISS', warm_hit: 'HIT', authenticated_bypass: 'BYPASS' }.freeze

  def initialize(directory, samples:)
    @directory = directory
    @samples = samples
    @store = ActiveSupport::Cache::FileStore.new(directory)
  end

  # Runs real Rails requests with serial sampling so SQL, CPU, and allocations
  # can be attributed to a single request. View timings are inclusive.
  def run
    old_store = Rails.cache
    Rails.cache = @store
    create_fixture
    @anonymous = client
    @authenticated = client
    @authenticated.post(Rails.application.routes.url_helpers.user_session_path,
                        params: { user: { email: @user.email, password: @user.password } })
    raise 'Password login failed' unless @authenticated.response.redirect?

    listeners = EVENTS.map do |event, metric|
      ActiveSupport::Notifications.monotonic_subscribe(event) do |_, start, finish, _, payload|
        record_event(metric, start, finish, payload) if @current
      end
    end

    request(:uncached)
    baseline_files = cache_files
    3.times { SCENARIOS.each_key { |scenario| request(scenario) } }
    observations = SCENARIOS.transform_values { [] }
    @samples.times do
      SCENARIOS.each_key { |scenario| observations.fetch(scenario) << request(scenario) }
    end

    detail_files = cache_files - baseline_files
    raise 'Expected the FileStore to contain Census cache entries' if detail_files.empty?

    puts JSON.pretty_generate(
      samples_per_scenario: @samples,
      household_records: @household.size,
      public_html_bytes: @anonymous.response.body.bytesize,
      census_cache_file_count: detail_files.size,
      census_cache_file_bytes: detail_files.sum(&:size),
      medians: observations.transform_values { |rows| medians(rows) }
    )
  ensure
    listeners&.each { |listener| ActiveSupport::Notifications.unsubscribe(listener) }
    Rails.cache = old_store
  end

  private

  def create_fixture
    timestamp = Time.current
    @user = FactoryBot.create(:administrator)
    locality = FactoryBot.create(:locality, name: 'Benchmark locality')
    FactoryBot.create(:locality, name: 'Benchmark neighboring locality')
    building = FactoryBot.create(:building, :reviewed, locality:, name: 'Benchmark house')
    person = FactoryBot.create(:person, first_name: 'Ada', last_name: 'Benchmark')
    @household = 10.times.map do |index|
      FactoryBot.create(
        :census1940_record, locality:, building:, person: index.zero? ? person : nil,
        first_name: index.zero? ? 'Ada' : "Member #{index}", last_name: 'Benchmark',
        relation_to_head: index.zero? ? 'Head' : 'Son', dwelling_number: '17',
        reviewed_at: timestamp, reviewed_by: @user, created_by: @user
      )
    end
    head = @household.first
    raise 'Expected all household peers' unless head.fellows.count == @household.size - 1

    routes = Rails.application.routes.url_helpers
    @path = routes.census_record_path(year: YEAR, id: head.id)
    @person_path = routes.person_path(person)
    @building_path = routes.building_path(building)
  end

  def client
    ActionDispatch::Integration::Session.new(Rails.application).tap { |session| session.host! 'localhost' }
  end

  def request(scenario)
    ENV['HF_CENSUS_ACTION_CACHE'] = scenario == :uncached ? '0' : '1'
    clear_detail_cache if scenario == :cold_miss
    session = scenario == :authenticated_bypass ? @authenticated : @anonymous
    measurements = EVENTS.values.to_h { |metric| [metric, 0.0] }.merge(sql_count: 0, layout_count: 0)

    @current = measurements
    allocations = GC.stat(:total_allocated_objects)
    cpu_started = Process.clock_gettime(Process::CLOCK_THREAD_CPUTIME_ID)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    ActiveRecord::Base.uncached do
      session.get(@path, headers: { 'Accept' => 'text/html' })
    end
    measurements[:wall_ms] = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1_000
    measurements[:cpu_ms] = (Process.clock_gettime(Process::CLOCK_THREAD_CPUTIME_ID) - cpu_started) * 1_000
    measurements[:allocations] = GC.stat(:total_allocated_objects) - allocations
    @current = nil

    verify_response(scenario, session.response)
    if scenario == :warm_hit && measurements[:layout_count].positive?
      raise 'Warm full-action cache hit rendered an Action View layout'
    end
    measurements
  ensure
    @current = nil
  end

  def clear_detail_cache
    @store.clear
    # Keep the application's unrelated settings lookup warm across scenarios.
    Setting.load
  ensure
    Setting.unload
  end

  def verify_response(scenario, response)
    outcome = response.headers[CACHE_HEADER]
    unless response.ok? && SCENARIOS.fetch(scenario) == outcome
      raise "#{scenario} returned HTTP #{response.status} with #{CACHE_HEADER}=#{outcome.inspect}"
    end

    if scenario == :authenticated_bypass
      html = Nokogiri::HTML(response.body)
      raise 'Expected signed-in edit controls' unless html.at_css('.census-record-actions a:has(.fa-pencil)')
    else
      verify_public_fixture(response.body) unless @public_html
      @public_html ||= response.body
      raise "Public HTML changed in #{scenario}" unless @public_html == response.body
    end
  end

  def verify_public_fixture(body)
    html = Nokogiri::HTML(body)
    [@person_path, @building_path].each do |path|
      raise "Expected a public link to #{path}" unless html.at_css("a[href='#{path}']")
    end
  end

  def record_event(metric, start, finish, payload)
    case metric
    when :sql_ms
      return if payload[:cached] || %w[SCHEMA TRANSACTION].include?(payload[:name])

      @current[:sql_count] += 1
    when :layout_ms
      @current[:layout_count] += 1
    end
    @current[metric] += (finish - start) * 1_000
  end

  def cache_files
    Dir.glob(File.join(@directory, '**', '*')).map { |path| Pathname.new(path) }.select(&:file?)
  end

  def medians(rows)
    rows.first.keys.to_h do |metric|
      values = rows.map { |row| row.fetch(metric) }.sort
      [metric, ((values[(values.size - 1) / 2] + values[values.size / 2]) / 2.0).round(2)]
    end
  end
end

database = ActiveRecord::Base.connection_db_config
local_hosts = [nil, '', 'localhost', '127.0.0.1', '::1']
unless Rails.env.test? && database.database.end_with?('_test') && local_hosts.include?(database.host)
  abort 'Use RAILS_ENV=test with a disposable local database whose name ends in _test.'
end

samples = Integer(ENV.fetch('HF_BENCHMARK_REQUESTS', '24'))
abort 'HF_BENCHMARK_REQUESTS must be positive.' unless samples.positive?

ENV['HF_RELEASE_REVISION'] ||= 'local-census-cache-benchmark'
ENV.delete('HF_SITE_LOOKUP_CACHE_DIR')
Rails.logger.level = Logger::WARN

Dir.mktmpdir('historyforge-census-detail-cache-') do |directory|
  ActiveRecord::Base.transaction do
    load Rails.root.join('db/seeds.rb')
    CensusDetailCacheBenchmark.new(directory, samples:).run
    raise ActiveRecord::Rollback
  end
end
