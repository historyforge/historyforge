# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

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

  it 'expires bodies across years when public People access changes' do
    setting = Setting.find_by!(key: 'people_public')
    original_value = setting.value
    record = create_record
    other_year = create_record(:census1940_record)

    expect { setting.update!(value: original_value == '1' ? '0' : '1') }
      .to change { version(record) }.and(change { version(other_year) })
  ensure
    setting&.update!(value: original_value)
  end

  %w[document_page_title google_analytics].each do |key|
    it "expires the cached page when the layout setting #{key} changes" do
      setting = Setting.find_or_initialize_by(key:)
      existed = setting.persisted?
      original_value = setting.value
      setting.group ||= Setting.find_by!(key: 'people_public').group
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
      record = create_record(notes: 'old transcription')
      attributes = { year: record.year, id: record.id, context: ['http://example.test', '', :en] }
      rendered = Queue.new
      resume = Queue.new
      late_writer = Thread.new do
        original_request = detail_cache.new(**attributes)
        old_html = record.class.find(record.id).notes
        rendered << true
        resume.pop
        original_request.write(old_html)
      end

      begin
        expect(rendered.pop(timeout: 5)).to be(true)
        record.update!(notes: 'corrected transcription')
        later_request = detail_cache.new(**attributes)
        expect(later_request.read).to be_nil
        expect(later_request.write(record.reload.notes)).to be(true)
      ensure
        resume << true
        late_writer.value
      end

      request_after_late_write = detail_cache.new(**attributes)
      expect(request_after_late_write.read).not_to eq('old transcription')
    end
  ensure
    allow(Rails).to receive(:cache).and_return(cache_store)
  end

  it 'prunes only old HTML directories and shares invalidation across releases' do
    Dir.mktmpdir('census-release-prune') do |directory|
      store = ActiveSupport::Cache::FileStore.new(directory)
      allow(Rails).to receive(:cache).and_return(store)
      allow(detail_cache).to receive(:release).and_return('old')
      record = create_record
      attributes = { year: record.year, id: record.id, context: ['http://example.test', '', :en] }
      old_request = detail_cache.new(**attributes)
      expect(old_request.write('old HTML')).to be(true)

      allow(detail_cache).to receive(:release).and_return('current')
      current_request = detail_cache.new(**attributes)
      expect(current_request.write('current HTML')).to be(true)
      expect(store.write('unrelated', 'keep')).to be(true)
      generations = version(record)

      allow(detail_cache).to receive(:release).and_return(nil)
      expect(detail_cache.prune_releases).to eq(0)
      expect(old_request.read).to eq('old HTML')

      allow(detail_cache).to receive(:release).and_return('current')
      expect(detail_cache.prune_releases).to eq(1)
      old_directory = Pathname.new(directory).join('census-html', 'release-old')
      expect(old_directory).not_to exist
      expect(current_request.read).to eq('current HTML')
      expect(store.read('unrelated')).to eq('keep')
      expect(version(record)).to eq(generations)

      expect(old_request.write('late HTML')).to be(true)
      expect(old_directory).to be_directory
      expect(current_request.read).to eq('current HTML')

      record.expire_public_detail_page
      expect(detail_cache.new(**attributes).read).to be_nil
      allow(detail_cache).to receive(:release).and_return('old')
      expect(detail_cache.new(**attributes).read).to be_nil
    end
  ensure
    allow(Rails).to receive(:cache).and_return(cache_store)
  end

  it 'suspends cached delivery for all workers after a FileStore invalidation failure' do
    Dir.mktmpdir('census-failed-invalidation') do |directory|
      store = ActiveSupport::Cache::FileStore.new(directory)
      allow(Rails).to receive(:cache).and_return(store)
      record = create_record
      key = detail_cache.generation_keys(year: record.year, id: record.id).last
      allow(store).to receive(:write).and_call_original
      allow(store).to receive(:write).with(key, anything, expires_in: 2 * detail_cache::HTML_RETENTION)
        .and_raise(Errno::EACCES)

      record.update!(notes: 'historical correction')
      Setting.load
      expect(detail_cache.refresh_public_settings).to be(true)
      expect(detail_cache.expire_year(year: record.year)).to be(true)
      expect(detail_cache.refresh_public_settings).to be(true)
      expect(detail_cache.expire_all(recover: true)).to be(true)
      expect(detail_cache.refresh_public_settings).to be(false)
    end
  ensure
    allow(Rails).to receive(:cache).and_return(cache_store)
    Setting.where(key: detail_cache::FAILURE_KEY).delete_all
  end

  it 'expires pages that display a changed locality' do
    record = create_record

    expect { @locality.update!(short_name: 'Corrected locality label') }.to(change { version(record) })
  end
end
