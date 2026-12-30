# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require 'tmpdir'

RSpec.describe 'Detail cache expiration tasks' do
  include CensusRegistryFixture
  around do |example|
    previous_url = ENV['BASE_URL']
    ENV['BASE_URL'] = 'https://expiry.example'
    previous_year = ENV.delete('YEAR')
    previous_jurisdiction = ENV.delete('JURISDICTION')
    Dir.mktmpdir do |directory|
      @store = ActiveSupport::Cache::FileStore.new(directory)
      example.run
    end
  ensure
    ENV['BASE_URL'] = previous_url
    ENV['YEAR'] = previous_year
    ENV['JURISDICTION'] = previous_jurisdiction
  end

  before do
    allow(Rails).to receive(:cache).and_return(@store)
  end

  [
    ['buildings', nil, nil, ['all']],
    ['people', nil, nil, ['all']],
    ['census', nil, nil, ['all']],
    ['census', '1920', nil, [1920]],
    ['census', '1920', 'us', %w[schedule us_federal_1920]]
  ].each do |family, year, jurisdiction, generation_scope|
    scope = [jurisdiction, year || 'all', family].compact.join(' ')

    it "reports a failed marker deletion and can retry expiry for #{scope}" do
      ENV['YEAR'] = year
      ENV['JURISDICTION'] = jurisdiction
      key = ["#{family}-public-detail", ENV.fetch('BASE_URL'), 'generation', *generation_scope].to_json
      marker = DetailPageGeneration.create!(key:, token: SecureRandom.uuid)
      allow(DetailPages::Generations).to receive(:expire).and_raise(ActiveRecord::StatementTimeout)

      expect do
        expect { invoke_expire(family) }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
      end.to output("#{family.capitalize} detail cache expiration failed. See the application log.\n").to_stderr

      expect(DetailPageGeneration.exists?(marker.id)).to be(true)
      allow(DetailPages::Generations).to receive(:expire).and_call_original
      expect { invoke_expire(family) }.not_to output.to_stderr
      expect(DetailPageGeneration.exists?(marker.id)).to be(false)
    end
  end

  it 'expires a year registered outside the federal census years' do
    definition = CensusRegistry.find('us_federal_1920').with(id: 'ny_state_1925', jurisdiction: 'ny', year: 1925)
    use_census_registry([definition])
    ENV['YEAR'] = '1925'

    key = ['census-public-detail', ENV.fetch('BASE_URL'), 'generation', 1925].to_json
    DetailPageGeneration.create!(key:, token: SecureRandom.uuid)
    expect { invoke_expire('census') }.not_to output.to_stderr
    expect(DetailPageGeneration.exists?(key)).to be(false)
  end

  [
    ['1901', nil, 'Unsupported census year: 1901'],
    [nil, 'us', 'Set YEAR when specifying JURISDICTION.'],
    ['1920', 'unknown', 'Unsupported census schedule: unknown 1920']
  ].each do |year, jurisdiction, message|
    it "aborts before writing a generation with YEAR=#{year.inspect} and JURISDICTION=#{jurisdiction.inspect}" do
      ENV['YEAR'] = year
      ENV['JURISDICTION'] = jurisdiction
      expect(DetailPages::Generations).not_to receive(:expire)

      expect do
        expect { invoke_expire('census') }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
      end.to output("#{message}\n").to_stderr
    end
  end

  it 'reclaims expired markers and HTML without removing live entries' do
    current = DetailPageGeneration.create!(key: 'current', token: SecureRandom.uuid)
    expired = DetailPageGeneration.create!(key: 'expired', token: SecureRandom.uuid, expires_at: 1.day.ago)
    @store.write('live', 'document', expires_in: 1.week)
    @store.write('stale', 'old', expires_in: 0.seconds)
    expect(@store).to receive(:cleanup).and_call_original
    invoke_task('census', 'cleanup')
    expect(DetailPageGeneration.exists?(current.id)).to be(true)
    expect(DetailPageGeneration.exists?(expired.id)).to be(false)
    expect(@store.read('live')).to eq('document')
    expect(Dir.glob(File.join(@store.cache_path, '**', 'stale'))).to be_empty
  end

  describe 'nightly FileStore size management' do
    def write_entry(key, age, expires_in: 1.week)
      @store.write(key, 'document', expires_in:)
      path = Dir.glob(File.join(@store.cache_path, '**', key)).fetch(0)
      File.utime(Time.now, age.ago.to_time, path)
      path
    end

    # Use actual allocated blocks so this exercises the same boundaries on
    # filesystems with different block sizes and directory allocation.
    def usage
      Dir.glob(File.join(@store.cache_path, '**', '*')).sum { |path| File.stat(path).blocks * 512 }
    end

    def thresholds(limit, target)
      stub_const('FileStoreCleanup::LIMIT', limit)
      stub_const('FileStoreCleanup::TARGET', target)
    end

    it 'measures after expiration and leaves the cache alone at exactly the limit' do
      write_entry('live', 2.days)
      limit = usage
      write_entry('stale', 1.day, expires_in: 0.seconds)
      expect(usage).to be > limit
      thresholds(limit, 0)

      invoke_task('census', 'cleanup')

      expect(usage).to eq(limit)
      expect(@store.read('live')).to eq('document')
    end

    it 'evicts the oldest writes down to the lower target, even if recently read' do
      write_entry('newest', 1.hour)
      write_entry('second', 2.hours)
      target = usage
      write_entry('oldest', 4.hours)
      write_entry('third', 3.hours)
      thresholds(usage - 1, target)
      File.write(File.join(@store.cache_path, '.keep'), 'keep')
      expect(@store.read('oldest')).to eq('document')

      invoke_task('census', 'cleanup')

      expect(@store.read_multi('oldest', 'third', 'second', 'newest')).to eq(
        'second' => 'document', 'newest' => 'document'
      )
      expect(usage).to eq(target)
      expect(File.read(File.join(@store.cache_path, '.keep'))).to eq('keep')
    end

    it 'preserves replacements and accounts for entries removed while sorting' do
      write_entry('replaced', 4.hours)
      target = usage
      write_entry('removed', 3.hours)
      write_entry('candidate', 2.hours)
      thresholds(usage - 1, target)
      cleanup = FileStoreCleanup.new(@store)
      allow(cleanup).to receive(:index_entries).and_wrap_original do |method, index|
        method.call(index).tap do
          @store.write('replaced', 'fresh')
          @store.delete('removed')
        end
      end

      expect(cleanup.call).to eq(1)
      expect(@store.read('replaced')).to eq('fresh')
      expect(@store.read('candidate')).to be_nil
    end

    it 'leaves non-FileStore caches intact while cleaning expired markers' do
      other = ActiveSupport::Cache::MemoryStore.new
      allow(Rails).to receive(:cache).and_return(other)
      other.write('live', 'document')
      expired = DetailPageGeneration.create!(key: 'expired', token: SecureRandom.uuid, expires_at: 1.day.ago)

      invoke_task('census', 'cleanup')

      expect(other.read('live')).to eq('document')
      expect(DetailPageGeneration.exists?(expired.id)).to be(false)
    end
  end

  def invoke_expire(family)
    invoke_task(family, 'expire')
  end

  def invoke_task(family, task)
    Rake.with_application do
      Rake::Task.define_task(:environment)
      load Rails.root.join("lib/tasks/#{family}_detail_cache.rake")
      Rake::Task["#{family}_detail_cache:#{task}"].invoke
    end
  end
end
