# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require 'tmpdir'

RSpec.describe 'Detail cache expiration tasks' do
  around do |example|
    previous_year = ENV['YEAR']
    ENV.delete('YEAR')
    Dir.mktmpdir do |directory|
      @store = ActiveSupport::Cache::FileStore.new(directory)
      example.run
    end
  ensure
    ENV['YEAR'] = previous_year
  end

  before do
    allow(Rails).to receive(:cache).and_return(@store)
  end

  [
    ['buildings', nil, 'Buildings'],
    ['people', nil, 'People'],
    ['census', nil, 'Census'],
    ['census', '1920', 'Census']
  ].each do |family, year, label|
    scope = year ? "#{year} #{family}" : "all #{family}"

    it "reports a failed generation write and can retry expiry for #{scope}" do
      ENV['YEAR'] = year
      allow(@store).to receive(:write).and_return(false)

      expect do
        expect { invoke_expire(family) }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
      end.to output("#{label} detail cache expiration failed. See the application log.\n").to_stderr

      generation_scope = year ? year.to_i : 'all'
      expect(@store).to receive(:write).with([anything, anything, 'generation', generation_scope], any_args)
                                       .and_call_original

      expect { invoke_expire(family) }.not_to output.to_stderr
    end
  end

  it 'rejects an unsupported Census year before writing a generation' do
    ENV['YEAR'] = '1901'
    expect(@store).not_to receive(:write)

    expect do
      expect { invoke_expire('census') }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
    end.to output("Unsupported census year: 1901\n").to_stderr
  end

  def invoke_expire(family)
    Rake.with_application do
      Rake::Task.define_task(:environment)
      load Rails.root.join("lib/tasks/#{family}_detail_cache.rake")
      Rake::Task["#{family}_detail_cache:expire"].invoke
    end
  end
end
