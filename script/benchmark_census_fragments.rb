# frozen_string_literal: true

# RAILS_ENV=test DATABASE_URL=postgresql:///hf_nested_census_test \
#   bin/rails runner --skip-executor script/benchmark_census_fragments.rb
require 'tmpdir'
require 'json'

class CensusFragmentBenchmark
  # Observe the real FileStore. Evict entries between requests outside timed regions.
  class Store < ActiveSupport::Cache::FileStore
    attr_reader :reads, :keys

    def initialize(directory)
      super
      @keys = {}
      @reads = {}
    end

    def read(key, **options)
      super.tap do |value|
        next unless key.is_a?(Array) && key.first == 'census-public-detail'

        name = key[-2] == 'fragment' ? key.last : :page
        @keys[name] = key
        @reads[name] = !value.nil?
      end
    end
  end

  # Controls use the current single-document cache. Cold pairs also remove the record marker.
  EXPECTED = {
    baseline: { page: false },
    first_baseline: { page: false },
    empty: { page: false, transcription: false, household: false },
    cold: { page: false, transcription: false, household: false },
    transcription: { page: false, transcription: true, household: false },
    both: { page: false, transcription: true, household: true },
    hit: { page: true }
  }.freeze

  def initialize(directory)
    @store = Store.new(directory)
    @session = ActionDispatch::Integration::Session.new(Rails.application)
    @session.host! 'localhost'
    @random = Random.new(894)
  end

  def run(samples)
    previous = Rails.cache
    Rails.cache = @store
    @locality = FactoryBot.create(:locality)
    @person = FactoryBot.create(:person)
    @building = FactoryBot.create(:building, :reviewed, locality: @locality)
    subscriber = ActiveSupport::Notifications.subscribe('sql.active_record') do |event|
      @queries += 1 unless event.payload[:cached] || %w[SCHEMA TRANSACTION].include?(event.payload[:name])
    end
    @queries = 0
    CensusYears.each do |year|
      prepare(year)
      3.times { round }
      sizes = @store.keys.transform_values { |key| File.size(@store.send(:normalize_key, key, {})) }
      puts JSON.generate(year:, bytes: @reference.bytesize, sizes:, rounds: Array.new(samples) { round })
    end
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber) if subscriber
    Rails.cache = previous
    Rails.configuration.x.detail_pages.delete(:benchmark_fragments)
  end

  private

  def prepare(year)
    rows = 10.times.map do |index|
      attrs = { locality: @locality, building: @building, person: index.zero? ? @person : nil,
                first_name: "Member#{index}", last_name: 'Benchmark', family_id: '1', dwelling_number: '17',
                page_number: 1, page_side: 'A', line_number: index + 1, reviewed_at: Time.current }
      attrs[:post_office] = 'Ithaca' if [1860, 1870].include?(year)
      attrs.merge!(enum_dist: '1', relation_to_head: index.zero? ? 'Head' : 'Son') if year >= 1880
      FactoryBot.create(:"census#{year}_record", **attrs)
    end
    raise "Unexpected #{year} household" unless rows.first.fellows.count == 9

    @record = rows.first
    @path = Rails.application.routes.url_helpers.polymorphic_path(@record)
    @store.keys.clear
    @reference = nil
    measure(:baseline)
    measure(:cold)
  end

  def round
    # Always follow a cold control with a cold nested request to repopulate
    # fragments for the new generation before sampling any warm scenario.
    groups = [[:first_baseline, :cold], [:empty], [:baseline], [:transcription], [:both], [:hit]]
    groups.shuffle(random: @random).flatten.to_h { |scenario| [scenario, measure(scenario)] }
  end

  def measure(scenario)
    expected = EXPECTED.fetch(scenario)
    Rails.configuration.x.detail_pages.benchmark_fragments = !%i[baseline first_baseline].include?(scenario)
    if %i[cold first_baseline].include?(scenario)
      CensusRecords::DetailPageCache.expire_record(definition: @record.census_definition, id: @record.id)
    end
    expected.each { |name, warm| @store.delete(@store.keys.fetch(name)) if !warm && @store.keys.key?(name) }
    @store.reads.clear
    @queries = 0
    allocations = GC.stat(:total_allocated_objects)
    cpu = Process.clock_gettime(:CLOCK_THREAD_CPUTIME_ID)
    start = Process.clock_gettime(:CLOCK_MONOTONIC)
    @session.get(@path, headers: { 'Accept' => 'text/html' })
    elapsed = (Process.clock_gettime(:CLOCK_MONOTONIC) - start) * 1000
    cpu = (Process.clock_gettime(:CLOCK_THREAD_CPUTIME_ID) - cpu) * 1000
    allocations = GC.stat(:total_allocated_objects) - allocations
    response = @session.response
    status = response.headers['X-HistoryForge-Detail-Cache']
    unless response.ok? && status == (scenario == :hit ? 'HIT' : 'MISS') && @store.reads == expected
      raise "#{@path} #{scenario} HTTP #{response.status} #{status} #{@store.reads.inspect}"
    end
    @reference ||= response.body
    raise "Changed HTML #{@path} #{scenario}" unless @reference == response.body
    raise 'Missing household' unless response.body.include?('Member9')

    raise "Expected one generation lookup, got #{@queries} queries" if scenario == :hit && @queries != 1

    [elapsed.round(3), cpu.round(3), allocations, @queries]
  end
end

db = ActiveRecord::Base.connection_db_config
unless Rails.env.test? && db.database == 'hf_nested_census_test' && [nil, '', 'localhost', '127.0.0.1', '::1'].include?(db.host)
  abort 'Use the disposable local hf_nested_census_test database.'
end

$stdout.sync = true
Rails.logger.level = Logger::WARN
ENV['HF_ACTION_CACHE'] = '1'
Dir.mktmpdir do |directory|
  ENV['HF_SITE_LOOKUP_CACHE_DIR'] = File.join(directory, 'lookups')
  load Rails.root.join('db/seeds.rb')
  CensusFragmentBenchmark.new(File.join(directory, 'html')).run(Integer(ENV.fetch('SAMPLES', 30)))
end
