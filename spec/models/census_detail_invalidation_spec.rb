# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe 'Census detail page invalidation', type: :model do
  include CensusRegistryFixture

  # The cache generations must reflect real commits, including the absence of a commit on rollback.
  self.use_transactional_tests = false

  let(:detail_cache) { CensusRecords::DetailPageCache }
  let(:cache_store) { ActiveSupport::Cache::MemoryStore.new }

  before do
    allow(Rails).to receive(:cache).and_return(cache_store)
    @records = []
    @locality = create(:locality)
  end

  after do
    # The single-year callback can link a generated Person on create or review.
    # Capture IDs before deleting the corresponding rows.
    linked_ids = @records.filter_map { |record| record.destroyed? ? record.person_id : record.reload.person_id }
    people = Person.where(id: linked_ids).to_a | [@person].compact
    @records.reverse_each { |record| record.destroy! unless record.destroyed? }
    people.each do |person|
      person.destroy! if person.persisted?
      AuditLog.where(loggable: person).delete_all
    end
    @building.destroy! if @building&.persisted?
    @locality&.destroy!
    Current.reset
  end

  def create_record(factory = :census1910_record, **attributes)
    create(factory, locality: @locality, reviewed_at: Time.current, **attributes).tap { |record| @records << record }
  end

  def version(record)
    detail_cache.version(definition: record.census_definition, id: record.id)
  end

  it 'expires records, schedules, and years independently' do
    federal = CensusRegistry.for_jurisdiction('us', 1910)
    state = federal.with(id: 'us_ny_test_1910', jurisdiction: 'us-ny')
    other_year = CensusRegistry.for_jurisdiction('us', 1920)
    version_for = ->(definition, id) { detail_cache.version(definition:, id:) }
    same_id_in_state = version_for.call(state, 1)
    other_federal_record = version_for.call(federal, 3)
    later_census = version_for.call(other_year, 1)
    cache_store.write('unrelated', 'keep')

    expect { detail_cache.expire_records(definition: federal, ids: [1, 2]) }
      .to change { version_for.call(federal, 1) }.and(change { version_for.call(federal, 2) })
    expect(version_for.call(federal, 3)).to eq(other_federal_record)
    expect(version_for.call(state, 1)).to eq(same_id_in_state)

    expect { detail_cache.expire_schedule(definition: state) }
      .to change { version_for.call(state, 1) }.and(change { version_for.call(state, 2) })
    expect(version_for.call(federal, 3)).to eq(other_federal_record)

    expect { detail_cache.expire_year(year: 1910) }
      .to change { version_for.call(federal, 3) }.and(change { version_for.call(state, 1) })
    expect(version_for.call(other_year, 1)).to eq(later_census)

    detail_cache.expire_all
    expect(version_for.call(other_year, 1)).not_to eq(later_census)
    expect(cache_store.read('unrelated')).to eq('keep')
  end

  context 'when two schedules share a year' do
    before do
      register_state_census
    end

    it 'expires an edited record and its household in the correct schedule' do
      federal = create_record
      state = create_record(:census1940_record, id: federal.id)
      peer = create_record(:census1940_record)
      original_federal = version(federal)

      expect { state.update!(first_name: 'Corrected') }
        .to change { version(state) }.and(change { version(peer) })
      expect { state.expire_public_detail_page }.to(change { version(state) })
      expect(version(federal)).to eq(original_federal)
    end

    it 'expires linked Census documents in both schedules when the locality label changes' do
      federal = create_record
      state = create_record(:census1940_record, id: federal.id)

      expect { @locality.update!(short_name: 'Corrected locality label') }
        .to change { version(federal) }.and(change { version(state) })
    end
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

  it 'expires 1950 household readers when a birth month changes the displayed infant age' do
    household = { first_name: 'Daisy', last_name: 'Drake', sex: 'F', race: 'W', family_id: '1',
                  enum_dist: '1', page_number: 1, page_side: 'A', relation_to_head: 'Daughter' }
    infant = create_record(:census1950_record, **household, line_number: 1)
    peer = create_record(:census1950_record, **household.merge(first_name: 'Dora'), line_number: 2)
    unrelated = create_record(:census1950_record, **household.merge(family_id: '2'), line_number: 3)
    unrelated_version = version(unrelated)

    expect { infant.update!(birth_month: 2) }
      .to change { version(infant) }.and(change { version(peer) })
    expect(version(unrelated)).to eq(unrelated_version)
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

  it 'expires pages across years when the public Data menu changes' do
    setting = Setting.find_by!(key: 'enabled_public_1910')
    original_value = setting.value
    record = create_record
    other_year = create_record(:census1940_record)

    expect { setting.update!(value: '0') }
      .to change { version(record) }.and(change { version(other_year) })
  ensure
    setting&.update!(value: original_value)
  end

  %w[document_page_title google_analytics].each do |key|
    it "expires the cached page when the layout setting #{key} changes" do
      setting = Setting.find_or_initialize_by(key:)
      existed = setting.persisted?
      original_value = setting.value
      setting.group ||= Setting.find_by!(key: 'enabled_public_1910').group
      record = create_record

      expect { setting.update!(value: 'Updated layout setting') }.to(change { version(record) })
    ensure
      if existed
        setting.update!(value: original_value)
      elsif setting&.persisted?
        setting.destroy!
      end
    end
  end

  it 'expires the cached page when a locality changes the picker' do
    record = create_record
    new_locality = nil
    expect { new_locality = create(:locality) }.to(change { version(record) })
  ensure
    new_locality&.destroy!
  end

  it 'cannot serve an old render that finishes writing after a different thread commits an edit' do
    Dir.mktmpdir('census-in-flight') do |directory|
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::FileStore.new(directory))
      Setting.load
      record = create_record(notes: 'old transcription')
      attributes = { definition: record.census_definition, id: record.id, context: ['http://example.test', '', :en] }
      rendered = Queue.new
      resume = Queue.new
      late_writer = Thread.new do
        Setting.load
        original_request = detail_cache.capture(**attributes)
        old_html = record.class.find(record.id).notes
        rendered << true
        resume.pop
        original_request.write(old_html)
      ensure
        Setting.unload
      end

      begin
        expect(rendered.pop(timeout: 5)).to be(true)
        record.update!(notes: 'corrected transcription')
        later_request = detail_cache.capture(**attributes)
        expect(later_request.read).to be_nil
        expect(later_request.write(record.reload.notes)).to be(true)
      ensure
        resume << true
        late_writer.value
      end

      request_after_late_write = detail_cache.capture(**attributes)
      expect(request_after_late_write.read).not_to eq('old transcription')
    end
  ensure
    allow(Rails).to receive(:cache).and_return(cache_store)
  end

  it 'logs the cache and error when a committed edit fails to invalidate it' do
    Dir.mktmpdir('census-failed-invalidation') do |directory|
      store = ActiveSupport::Cache::FileStore.new(directory)
      allow(Rails).to receive(:cache).and_return(store)
      record = create_record
      original_generation = version(record)
      key = detail_cache.generation_keys(definition: record.census_definition, id: record.id).last
      allow(store).to receive(:write).and_call_original
      allow(store).to receive(:write).with(key, anything, expires_in: 2 * detail_cache::HTML_RETENTION)
        .and_raise(Errno::EACCES)
      allow(Rails.logger).to receive(:error).and_call_original

      record.update!(notes: 'historical correction')

      expect(record.reload.notes).to eq('historical correction')
      expect(version(record)).to eq(original_generation)
      expect(Rails.logger).to have_received(:error)
        .with('Census detail cache invalidation failed: Errno::EACCES: Permission denied')
    end
  ensure
    allow(Rails).to receive(:cache).and_return(cache_store)
  end

  it 'expires pages that display a changed locality' do
    record = create_record

    expect { @locality.update!(short_name: 'Corrected locality label') }.to(change { version(record) })
  end
end
