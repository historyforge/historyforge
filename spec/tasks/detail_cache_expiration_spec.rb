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

    # Use real document keys, captured generations and Rails serialization.
    def write_detail(cache, id, age, context: ['https://expiry.example', '', :en], **options)
      before = Dir.glob(File.join(@store.cache_path, '**', '*')).select { |path| File.file?(path) }
      entry = cache.capture(id:, context:, **options)
      expect(entry.write('public document' * 300)).to be(true)
      files = Dir.glob(File.join(@store.cache_path, '**', '*')).select { |path| File.file?(path) }
      File.utime(Time.now, age.ago.to_time, (files - before).sole)
      entry
    end

    context 'when releases change' do
      include ActiveSupport::Testing::TimeHelpers

      before { Setting.load }
      after { Setting.unload }

      it 'reassembles split layout digests and prefers obsolete HTML to an older current document' do
        active = write_detail(People::DetailPageCache, 1, 5.days)
        target = usage
        allow(DetailPages::LayoutAssets).to receive(:version).and_return('b' * 64)
        obsolete = write_detail(People::DetailPageCache, 20, 1.day,
                                context: ['https://expiry.example', '', :en, 'x' * 75])
        expect(Dir.glob(File.join(@store.cache_path, '**', '*'))).to include(
          a_string_matching(%r{b+/b+\z})
        )
        allow(DetailPages::LayoutAssets).to receive(:version).and_call_original
        thresholds(usage - 1, target)

        invoke_task('census', 'cleanup')

        expect(obsolete.read).to be_nil
        expect(active.read).to be_present
      end

      [People::DetailPageCache, Buildings::DetailPageCache, CensusRecords::DetailPageCache].each do |cache|
        it "compares the HTML version with the current #{cache} version" do
          options = cache == CensusRecords::DetailPageCache ? { definition: CensusRegistry.find('us_federal_1920') } : {}
          other = cache == People::DetailPageCache ? Buildings::DetailPageCache : People::DetailPageCache
          active = write_detail(other, 1, 4.days)
          target = usage
          obsolete = write_detail(cache, 2, 2.days, **options)
          stub_const("#{cache}::HTML_CACHE_VERSION", cache::HTML_CACHE_VERSION + 1)
          thresholds(usage - 1, target)

          invoke_task('census', 'cleanup')

          expect(obsolete.read).to be_nil
          expect(active.read).to be_present
        end
      end

      it 'protects old writes during deployment grace unless a generation has also retired' do
        outgoing = write_detail(Buildings::DetailPageCache, 1, 5.days)
        retired = write_detail(Buildings::DetailPageCache, 2, 2.days)
        Buildings::DetailPageCache.expire_records([2])
        allow(DetailPages::LayoutAssets).to receive(:version).and_return('a' * 64)
        invoke_task('census', 'mark_deployment')
        thresholds(1, 0)

        travel 14.minutes do
          invoke_task('census', 'cleanup')
          expect(outgoing.read).to be_present
          expect(retired.read).to be_nil
        end
        travel 16.minutes do
          invoke_task('census', 'cleanup')
          expect(outgoing.read).to be_nil
        end
      end

      it 'protects recent mismatches even when the deployment marker has expired' do
        recent = write_detail(People::DetailPageCache, 1, 10.minutes)
        stub_const('People::DetailPageCache::HTML_CACHE_VERSION', People::DetailPageCache::HTML_CACHE_VERSION + 1)
        thresholds(1, 0)

        invoke_task('census', 'cleanup')
        expect(recent.read).to be_present
        travel 6.minutes do
          invoke_task('census', 'cleanup')
          expect(recent.read).to be_nil
        end
      end
    end

    it 'evicts the oldest retired generation first across families, stopping at the target' do
      Setting.load
      live = write_detail(People::DetailPageCache, 1, 5.days)
      newer = write_detail(Buildings::DetailPageCache, 2, 1.day)
      target = usage
      definition = CensusRegistry.find('us_federal_1920')
      older = write_detail(CensusRecords::DetailPageCache, 3, 3.days, definition:)
      CensusRecords::DetailPageCache.expire_schedule(definition:)
      Buildings::DetailPageCache.expire_records([2])
      thresholds(usage - 1, target)

      invoke_task('census', 'cleanup')

      expect(older.read).to be_nil
      expect(newer.read).to be_present
      expect(live.read).to be_present
      expect(usage).to eq(target)
    ensure
      Setting.unload
    end

    it 'batches live markers and falls back to oldest live files only after retired versions' do
      Setting.load
      stub_const('DetailPages::GenerationSnapshot::BATCH_SIZE', 2)
      keep = write_detail(People::DetailPageCache, 1, 2.days)
      target = usage
      oldest = write_detail(People::DetailPageCache, 2, 4.days)
      retired = write_detail(People::DetailPageCache, 3, 1.day)
      People::DetailPageCache.expire_records([3])
      People::DetailPageCache.capture(id: 3, context: [])
      thresholds(usage - 1, target)
      queries = []
      listener = ->(event) { queries << event.payload[:sql] }
      ActiveSupport::Notifications.subscribed(listener, 'sql.active_record') { invoke_task('census', 'cleanup') }

      expect(queries.grep(/FETCH FORWARD 2 FROM cleanup_generations/).size).to be >= 2
      expect(queries.grep(/FROM detail_page_generations WHERE key IN/)).to be_empty
      expect(retired.read).to be_nil
      expect(oldest.read).to be_nil
      expect(keep.read).to be_present
    ensure
      Setting.unload
    end

    it 'protects a new document whose tokens were created after the generation snapshot' do
      Setting.load
      write_entry('old', 3.days)
      thresholds(usage - 1, 0)
      fresh = nil
      allow(DetailPages::GenerationSnapshot).to receive(:load).and_wrap_original do |method|
        method.call.tap do
          fresh = People::DetailPageCache.capture(id: 42, context: [])
          expect(fresh.write('just published')).to be(true)
        end
      end

      invoke_task('census', 'cleanup')

      expect(fresh.read).to eq('just published')
      expect(@store.read('old')).to be_nil
    ensure
      Setting.unload
    end

    it 'restores an atomic replacement between the final stat and eviction' do
      write_entry('racing', 1.day)
      thresholds(usage - 1, 0)
      cleanup = FileStoreCleanup.new(@store)
      allow(cleanup).to receive(:evict).and_wrap_original do |method, *args|
        @store.write('racing', 'fresh')
        method.call(*args)
      end

      expect(cleanup.call).to eq(0)
      expect(@store.read('racing')).to eq('fresh')
    end

    it 'measures after expiration and leaves the cache alone at exactly the limit' do
      write_entry('live', 2.days)
      limit = usage
      write_entry('stale', 1.day, expires_in: 0.seconds)
      expect(usage).to be > limit
      thresholds(limit, 0)
      expect(DetailPages::GenerationSnapshot).not_to receive(:load)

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
