# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require 'tmpdir'

RSpec.describe 'Detail cache expiration tasks' do
  around do |example|
    previous_year = ENV.delete('YEAR')
    previous_jurisdiction = ENV.delete('JURISDICTION')
    Dir.mktmpdir do |directory|
      @store = ActiveSupport::Cache::FileStore.new(directory)
      example.run
    end
  ensure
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

    it "reports a failed generation write and can retry expiry for #{scope}" do
      ENV['YEAR'] = year
      ENV['JURISDICTION'] = jurisdiction
      allow(@store).to receive(:write).and_return(false)

      expect do
        expect { invoke_expire(family) }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
      end.to output("#{family.capitalize} detail cache expiration failed. See the application log.\n").to_stderr

      expect(@store).to receive(:write).with([anything, anything, 'generation', *generation_scope], any_args)
                                       .once.and_call_original

      expect { invoke_expire(family) }.not_to output.to_stderr
    end
  end

  it 'expires a year registered outside the federal census years' do
    definition = CensusRegistry.find('us_federal_1920').with(id: 'ny_state_1925', jurisdiction: 'ny', year: 1925)
    allow(CensusRegistry).to receive(:for_year).with('1925').and_return([definition])
    ENV['YEAR'] = '1925'

    expect(@store).to receive(:write).with([anything, anything, 'generation', 1925], any_args).once.and_call_original

    expect { invoke_expire('census') }.not_to output.to_stderr
  end

  [
    ['1901', nil, 'Unsupported census year: 1901'],
    [nil, 'us', 'Set YEAR when specifying JURISDICTION.'],
    ['1920', 'unknown', 'Unsupported census schedule: unknown 1920']
  ].each do |year, jurisdiction, message|
    it "aborts before writing a generation with YEAR=#{year.inspect} and JURISDICTION=#{jurisdiction.inspect}" do
      ENV['YEAR'] = year
      ENV['JURISDICTION'] = jurisdiction
      expect(@store).not_to receive(:write)

      expect do
        expect { invoke_expire('census') }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
      end.to output("#{message}\n").to_stderr
    end
  end

  def invoke_expire(family)
    Rake.with_application do
      Rake::Task.define_task(:environment)
      load Rails.root.join("lib/tasks/#{family}_detail_cache.rake")
      Rake::Task["#{family}_detail_cache:expire"].invoke
    end
  end
end
