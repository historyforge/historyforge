# frozen_string_literal: true

require 'rails_helper'

RSpec.shared_context 'committed buildings' do
  before do
    @locality = create(:locality)
    @source = create(:building, :reviewed, locality: @locality, architects: [])
    @target = create(:building, locality: @locality, architects: [])
    @address = @source.addresses.create!(name: 'Wharf')
  end

  after do
    [@source, @target].each do |building|
      Building.find_by(id: building.id)&.destroy!
      AuditLog.where(loggable: building).delete_all
    end
    @locality.destroy!
    Current.reset
  end

  def independently(&block)
    worker = Thread.new { ApplicationRecord.with_connection(&block) }
    raise 'Concurrent building operation blocked' unless worker.join(5)

    worker.value
  ensure
    worker.kill.join if worker&.alive?
  end

  def destinations
    documents = GlobalSearch::Ranking.new(filter: 'building').visible_documents
    documents.where(source_type: 'address', source_id: @address.id).pluck(:result_id)
  end
end

RSpec.describe SearchDocument, 'concurrent review' do
  self.use_transactional_tests = false
  include_context 'committed buildings'

  it 'publishes an address moved while the receiving building is being reviewed' do
    Building.transaction do
      @target.update!(reviewed_at: Time.current)
      independently { Address.find(@address.id).update!(building_id: @target.id) }
      expect(independently { destinations }).to be_empty
    end
    expect(destinations).to eq([@target.id])
    expect(GlobalSearch::Maintenance.new('address').verify).to be_empty
  end
end

RSpec.describe SearchDocument, 'transaction boundaries' do
  self.use_transactional_tests = false
  include_context 'committed buildings'

  it 'exposes the old owner until a merge commits and the new owner until destruction commits' do
    @target.update!(reviewed_at: Time.current)
    Building.transaction do
      Buildings::Merge.call(source: @source, target: @target)
      expect(independently { destinations }).to eq([@source.id])
    end
    expect(destinations).to eq([@target.id])
    Building.transaction do
      @target.reload.destroy!
      expect(independently { destinations }).to eq([@target.id])
    end
    expect(destinations).to be_empty
    expect(GlobalSearch::Maintenance.new('address').verify).to be_empty
  end
end
