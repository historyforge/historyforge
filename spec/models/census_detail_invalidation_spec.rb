# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census detail page invalidation', type: :model do
  # The cache generations must reflect real commits, including the absence of a commit on rollback.
  self.use_transactional_tests = false

  let(:detail_cache) { CensusRecords::DetailPageCache }
  let(:cache_store) { ActiveSupport::Cache::MemoryStore.new }

  before do
    allow(Rails).to receive(:cache).and_return(cache_store)
    allow(CensusRecords::OnlyOneCensusYear).to receive(:call).and_return(false)
    @records = []
    @locality = create(:locality)
  end

  after do
    @records.reverse_each { |record| record.destroy! unless record.destroyed? }
    @building.destroy! if @building&.persisted?
    AuditLog.where(loggable: @person).delete_all if @person
    @person.destroy! if @person&.persisted?
    @locality&.destroy!
    Current.reset
  end

  def create_record(factory = :census1910_record, **attributes)
    create(factory, locality: @locality, reviewed_at: Time.current, **attributes).tap { |record| @records << record }
  end

  def version(record)
    detail_cache.version(year: record.class.year, id: record.id)
  end

  it 'expires only the selected records or years and preserves unrelated cache entries' do
    version_for = ->(year, id) { detail_cache.version(year:, id:) }
    first = version_for.call(1910, 1)
    second = version_for.call(1910, 2)
    third = version_for.call(1910, 3)
    other_year = version_for.call(1920, 1)
    cache_store.write('unrelated', 'keep')

    detail_cache.expire_records(year: 1910, ids: [1, 2])
    expect(version_for.call(1910, 1)).not_to eq(first)
    expect(version_for.call(1910, 2)).not_to eq(second)
    expect(version_for.call(1910, 3)).to eq(third)

    detail_cache.expire_year(year: 1910)
    expect(version_for.call(1910, 3)).not_to eq(third)
    expect(version_for.call(1920, 1)).to eq(other_year)

    detail_cache.expire_all
    expect(version_for.call(1920, 1)).not_to eq(other_year)
    expect(cache_store.read('unrelated')).to eq('keep')
  end

  it 'expires details when an attached CMS layout or its widgets change' do
    record = create_record
    page = Cms::Page.create!(controller: 'CensusRecords::MainController', action: 'show', title: 'Census wrapper')
    widget = page.widgets.create!(name: 'header', human_name: 'Header')

    expect { widget.update!(human_name: 'Updated header') }.to(change { version(record) })
    expect { page.update!(action: 'edit') }.to(change { version(record) })
    expect { widget.destroy! }.not_to(change { version(record) })
  ensure
    page&.destroy!
  end

  it 'expires the record and its household only after a change commits' do
    record = create_record
    peer = create_record
    unrelated = create_record(family_id: '2')
    original_record = version(record)
    original_peer = version(peer)
    original_unrelated = version(unrelated)

    Census1910Record.transaction do
      record.update!(first_name: 'Corrected')
      expect(version(record)).to eq(original_record)
      expect(version(peer)).to eq(original_peer)
    end

    expect(version(record)).not_to eq(original_record)
    expect(version(peer)).not_to eq(original_peer)
    expect(version(unrelated)).to eq(original_unrelated)
  end

  it 'expires the record on touch and expires both its page and its household on destroy' do
    record = create_record
    peer = create_record

    peer_generation = version(peer)
    expect { record.touch }.to(change { version(record) })
    expect(version(peer)).to eq(peer_generation)

    record.family_id = '2'
    expect { record.destroy! }.to change { version(record) }.and(change { version(peer) })
  end

  it 'expires household readers when a touch publishes a record' do
    record = create_record(reviewed_at: nil)
    peer = create_record

    expect { record.touch(:reviewed_at) }.to(change { version(peer) })
  end

  it 'keeps the record and household generations on rollback' do
    record = create_record
    old_peer = create_record
    new_peer = create_record(family_id: '2')
    records = [record, old_peer, new_peer]
    original_versions = records.map { |row| version(row) }

    Census1910Record.transaction do
      record.update!(family_id: '2')
      raise ActiveRecord::Rollback
    end

    expect(record.reload.family_id).to eq('1')
    expect(records.map { |row| version(row) }).to eq(original_versions)
  end

  it 'expires both households when a record is reassigned' do
    record = create_record
    old_peer = create_record
    new_peer = create_record(family_id: '2')

    expect { record.update!(family_id: '2') }
      .to change { version(old_peer) }.and(change { version(new_peer) })
  end

  it 'expires an unhoused anchor with no dwelling when its housed peer changes' do
    @building = build(:building, locality: @locality, architects: [])
    @building.save!
    anchor = create_record(:census1940_record, dwelling_number: nil)
    housed = create_record(:census1940_record, dwelling_number: '1', building: @building)

    expect(anchor.fellows).to include(housed)
    expect(housed.fellows).not_to include(anchor)
    expect { housed.update!(first_name: 'Corrected') }.to(change { version(anchor) })
  end

  it 'expires household pages when a record loses public visibility' do
    record = create_record
    peer = create_record

    expect { record.update!(reviewed_at: nil) }
      .to change { version(record) }.and(change { version(peer) })
  end

  it 'expires pages that display a changed building or address' do
    @building = build(:building, locality: @locality, architects: [])
    @building.save!
    record = create_record(building: @building)

    expect { @building.update!(name: 'Corrected building name') }.to(change { version(record) })
    expect { @building.addresses.first.update!(house_number: '501') }.to(change { version(record) })
  end

  it 'expires connected pages when a person is deleted and their census links are cleared' do
    @person = create(:person)
    record = create_record(person: @person)

    expect { @person.destroy! }.to(change { version(record) })
    expect(record.reload.person_id).to be_nil
  end

  it 'expires detail pages across years when a public year is disabled' do
    setting = Setting.find_by!(key: 'enabled_public_1910')
    original_value = setting.value
    record = create_record
    other_year = create_record(:census1940_record)

    expect { setting.update!(value: '0') }
      .to change { version(record) }.and(change { version(other_year) })
  ensure
    setting&.update!(value: original_value)
  end

  it 'expires pages that display a changed locality' do
    record = create_record

    expect { @locality.update!(short_name: 'Corrected locality label') }.to(change { version(record) })
  end
end
