# frozen_string_literal: true

require 'rails_helper'

RSpec.describe DetailPages::Generations do
  self.use_transactional_tests = false

  let(:installation) { SecureRandom.uuid }
  let(:keys) { [['people-public-detail', installation, 'generation', 'all'], ['people-public-detail', installation, 'generation', 77]] }
  let(:markers) { DetailPageGeneration.where(key: keys.map(&:to_json)) }

  after { markers.delete_all }

  it 'persists distinct UUIDs without a database token default' do
    column = DetailPageGeneration.connection.columns(:detail_page_generations).find { |c| c.name == 'token' }
    expect(column.null).to be(false)
    expect(column.default).to be_nil
    expect(column.default_function).to be_nil

    tokens = described_class.fetch(keys)
    expect(tokens).to all(match(/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/))
    expect(tokens.uniq.size).to eq(2)
    expect(markers.pluck(:token)).to match_array(tokens)
  end

  it 'preserves order, does not extend deadlines, and replaces only expired markers' do
    expect(described_class.fetch(keys, read_only: true)).to be_nil
    expect(markers).to be_empty
    original = described_class.fetch(keys)
    expect(original.uniq.size).to eq(2)
    deadlines = markers.pluck(:key, :expires_at).to_h
    expect(deadlines.values).to all(be_within(1.minute).of(14.days.from_now))
    expect(described_class.fetch(keys.reverse)).to eq(original.reverse)
    expect(markers.pluck(:key, :expires_at).to_h).to eq(deadlines)

    expired = markers.find(keys.last.to_json)
    expired.update!(expires_at: 1.hour.ago)
    expect(described_class.fetch(keys, read_only: true)).to be_nil
    expect(expired.reload.token).to eq(original.last)
    renewed = described_class.fetch(keys)
    expect(renewed.first).to eq(original.first)
    expect(renewed.last).not_to eq(original.last)
    expect(expired.reload.expires_at).to be_within(1.minute).of(14.days.from_now)
  end

  it 'keeps the UUID and deadline when another connection creates the marker between SELECT and INSERT' do
    reader = Thread.current
    winner = nil
    listener = lambda do |event|
      next unless Thread.current == reader && event.payload[:name] == 'Detail page generations'

      winner = Thread.new do
        DetailPageGeneration.connection_pool.with_connection do
          DetailPageGeneration.create!(key: keys.last.to_json, token: SecureRandom.uuid, expires_at: 1.day.from_now).reload
        end
      end.value
    end

    snapshot = ActiveSupport::Notifications.subscribed(listener, 'sql.active_record') { described_class.fetch(keys) }
    expect(snapshot.last).to eq(winner.token)
    expect(markers.find(winner.key).expires_at).to eq(winner.expires_at)
    expect(described_class.fetch(keys)).to eq(snapshot)
  end

  it 'observes invalidation by another connection even with the Rails query cache enabled' do
    DetailPageGeneration.cache do
      before = described_class.fetch(keys)
      expect(described_class.fetch(keys)).to eq(before)
      Thread.new do
        DetailPageGeneration.connection_pool.with_connection { described_class.expire(keys.last(1)) }
      end.value
      expect(described_class.fetch(keys, read_only: true)).to be_nil
      after = described_class.fetch(keys)
      expect(after.first).to eq(before.first)
      expect(after.last).not_to eq(before.last)
    end
  end
end
