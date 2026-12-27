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
