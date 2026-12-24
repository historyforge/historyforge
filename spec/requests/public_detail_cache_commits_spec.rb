# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public detail cache after committed record changes', type: :request do
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:guest) { open_session }

  around do |example|
    previous = ENV['HF_ACTION_CACHE']
    ENV['HF_ACTION_CACHE'] = '1'
    example.run
  ensure
    ENV['HF_ACTION_CACHE'] = previous
  end

  before do
    @created_records = []
    allow(Rails).to receive(:cache).and_return(store)
  end

  after do
    @created_records.reverse_each do |record|
      AuditLog.where(loggable: record).delete_all
      record.class.find_by(id: record.id)&.destroy!
    end
    Current.reset
  end

  def track(record)
    @created_records << record
    record
  end

  def warm(path)
    guest.get path
    expect(guest.response).to have_http_status(:ok)
    expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('MISS')
    guest.get path
    expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')
    guest.response.body
  end

  def expect_missing(path)
    expect { guest.get path }.to raise_error(ActiveRecord::RecordNotFound)
  end

  def expect_no_record_queries(path, table)
    queries = []
    capture = ->(event) { queries << event.payload.fetch(:sql) }
    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
      guest.get path
      expect(guest.response).to have_http_status(:ok)
      expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')

      guest.head path
      expect(guest.response).to have_http_status(:ok)
      expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')
      expect(guest.response.body).to be_empty
    end
    expect(queries.grep(/\bFROM "#{Regexp.escape(table)}"/i)).to be_empty
  end

  it 'uses warm People, Building and Census GET and HEAD without querying historical rows' do
    locality = track(create(:locality))
    person = track(create(:person))
    building = track(create(:building, :reviewed, locality:))
    row = track(create(:census1910_record, locality:, person:, building:, reviewed_at: Time.current))

    [person, building, row].each do |record|
      path = polymorphic_path(record)
      warm(path)
      expect_no_record_queries(path, record.class.table_name)
    end
  end

  it 'expires each resource after its normal destroy action commits' do
    locality = track(create(:locality))
    person = track(create(:person))
    building = track(create(:building, :reviewed, locality:))
    row = track(create(:census1910_record, locality:, person:, reviewed_at: Time.current))
    administrator = track(create(:administrator))

    [row, building, person].each do |record|
      path = polymorphic_path(record)
      warm(path)
      sign_in administrator
      delete path
      expect(response).to have_http_status(:redirect)
      expect(record.class.exists?(record.id)).to be(false)
      expect_missing(path)
    end
  end

  it 'expires both People pages and linked Census HTML after the normal merge' do
    locality = track(create(:locality))
    source = track(create(:person, description: 'A story transferred by the merge.'))
    target = track(create(:person))
    row = track(create(:census1910_record, locality:, person: source, reviewed_at: Time.current))
    source_path, target_path, census_path = [source, target, row].map { |record| polymorphic_path(record) }

    warm(source_path)
    expect(warm(target_path)).not_to include('A story transferred by the merge.')
    expect(warm(census_path)).to include(source_path)

    sign_in track(create(:administrator))
    post person_merges_path(target), params: { merge_id: source.id }
    expect(response).to redirect_to(target_path)
    expect_missing(source_path)

    expect(warm(target_path)).to include('A story transferred by the merge.', census_path)
    expect(warm(census_path)).to include(target_path)
  end

  it 'expires both Building pages and linked Census HTML after the normal merge' do
    locality = track(create(:locality))
    source = track(create(:building, :reviewed, locality:))
    target = track(create(:building, :reviewed, locality:))
    person = track(create(:person))
    row = track(create(:census1910_record, locality:, person:, building: source, reviewed_at: Time.current))
    source_path, target_path, census_path = [source, target, row].map { |record| polymorphic_path(record) }

    warm(source_path)
    expect(warm(target_path)).not_to include(census_path)
    expect(warm(census_path)).to include(source_path)

    sign_in track(create(:administrator))
    post building_merges_path(target), params: { merge_id: source.id }
    expect(response).to redirect_to(target_path)
    expect_missing(source_path)

    expect(warm(target_path)).to include(census_path)
    expect(warm(census_path)).to include(target_path)
  end
end
