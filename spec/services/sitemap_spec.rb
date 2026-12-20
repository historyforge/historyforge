# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe Sitemap do
  include ActiveSupport::Testing::TimeHelpers

  let(:url_options) { { host: 'history.example', protocol: 'https' } }

  it 'lets another FileStore reader reuse an expired document during refresh' do
    Dir.mktmpdir do |directory|
      writer = ActiveSupport::Cache::FileStore.new(directory)
      reader = ActiveSupport::Cache::FileStore.new(directory)
      allow(Rails).to receive(:cache).and_return(writer)
      original = described_class.cached_document(Person, url_options, 'shard', 0) { '<old/>' }

      travel 24.hours + 1.second do
        refreshed = described_class.cached_document(Person, url_options, 'shard', 0) do
          allow(Rails).to receive(:cache).and_return(reader)
          overlapping = described_class.cached_document(Person, url_options, 'shard', 0) do
            raise 'An overlapping request should reuse the expired document'
          end
          expect(overlapping).to eq(original)
          '<new/>'
        end

        expect(refreshed.fetch(:xml)).to eq('<new/>')
        expect(refreshed.fetch(:etag)).not_to eq(original.fetch(:etag))
        expect(described_class.cached_document(Person, url_options, 'shard', 0)).to eq(refreshed)
      end
    end
  end

  it 'keeps documents for separate installation databases apart in a shared store' do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    first = Person.connection_db_config
    second = ActiveRecord::DatabaseConfigurations::HashConfig.new(
      first.env_name, first.name, first.configuration_hash.merge(database: 'other_installation')
    )

    original = described_class.cached_document(Person, url_options, 'shard', 0) { '<first/>' }
    allow(Person).to receive(:connection_db_config).and_return(second)
    other = described_class.cached_document(Person, url_options, 'shard', 0) { '<second/>' }
    expect(other.fetch(:xml)).to eq('<second/>')
    expect(other.fetch(:etag)).not_to eq(original.fetch(:etag))
    allow(Person).to receive(:connection_db_config).and_return(first)
    expect(described_class.cached_document(Person, url_options, 'shard', 0)).to eq(original)
  end
end
