# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census reviews', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:schedule) { { jurisdiction: 'us', year: 1910 } }
  let(:reviewer) do
    create(:census_taker).tap { |user| user.add_role(Role.find_by(name: 'reviewer')) }
  end

  it 'publishes an unreviewed record and preserves attribution on repeat' do
    record = create(:census1910_record)
    allow(DetailPages::Cache).to receive(:enabled?).and_return(true)
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    record_path = census_record_path(**schedule, id: record.id)
    guest = open_session
    guest.get record_path
    expect(guest.response).to have_http_status(:redirect)
    expect(URI.parse(guest.response.location).path).to eq(root_path)

    sign_in reviewer
    path = reviewed_census_record_path(**schedule, id: record.id)
    put path
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts').text).to include('marked as reviewed')
    reviewed_at = record.reload.reviewed_at
    expect(record.reviewed_by).to eq(reviewer)

    guest.get record_path
    expect(guest.response).to have_http_status(:ok)
    expect(guest.response.parsed_body.at_css('h1').text).to include(record.last_name)
    guest.get record_path
    expect(guest.response.headers['X-HistoryForge-Detail-Cache']).to eq('HIT')

    sign_in create(:administrator)
    put path
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts').text).to include('already reviewed')
    expect(record.reload).to have_attributes(reviewed_at:, reviewed_by: reviewer)
  end

  it 'shows actual validation errors and leaves a record unpublished' do
    sign_in reviewer
    record = create(:census1910_record)
    record.update_columns(relation_to_head: nil)

    put reviewed_census_record_path(**schedule, id: record.id)
    expect(response).to redirect_to(census_record_path(**schedule, id: record.id))
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts').text).to include('could not be reviewed', "can't be blank")
    expect(record.reload).to have_attributes(reviewed_at: nil, reviewed_by_id: nil)
  end

  it 'continues a bulk review after individual failures and reports the selected outcomes' do
    sign_in reviewer
    attributes = { last_name: 'Smith' }
    valid = create(:census1910_record, **attributes)
    invalid = create(:census1910_record, **attributes)
    invalid.update_columns(relation_to_head: nil)
    original_reviewer = create(:active_user)
    existing = create(:census1910_record, **attributes, reviewed_by: original_reviewer, reviewed_at: 1.day.ago)
    published_at = existing.reload.reviewed_at
    outsider = create(:census1910_record, last_name: 'Jones')

    criteria = { s: { last_name_eq: 'Smith' } }
    search = census_search_path(**schedule, **criteria)
    legacy = legacy_census_search_url(year: 1910, **criteria)
    post bulk_review_census_records_path(**schedule), params: criteria, headers: { 'HTTP_REFERER' => legacy }

    expect(response).to redirect_to(search)
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts').text)
      .to include('1 census record marked as reviewed.', '1 already reviewed.', '1 failed.')
    expect(valid.reload.reviewed_by).to eq(reviewer)
    expect(invalid.reload).to have_attributes(reviewed_at: nil, reviewed_by_id: nil)
    expect(existing.reload).to have_attributes(reviewed_at: published_at, reviewed_by: original_reviewer)
    expect(outsider.reload).not_to be_reviewed
  end

  it 'applies the 100-record cap even if the request asks for a larger range' do
    sign_in reviewer
    locality = create(:locality)
    records = 101.times.map do |index|
      create(:census1910_record, locality:, page_number: index / 50 + 1, line_number: index % 50 + 1)
    end

    post bulk_review_census_records_path(**schedule), params: { to: 101 }
    expect(response).to have_http_status(:redirect)
    expect(Census1910Record.where(id: records.first(100).map(&:id)).reviewed.count).to eq(100)
    expect(records.last.reload).not_to be_reviewed
  end

  it 'restricts ordinary users and hidden schedules before any review is attempted' do
    record = create(:census1910_record)
    path = reviewed_census_record_path(**schedule, id: record.id)
    sign_in create(:active_user)
    put path
    expect(response).to redirect_to(root_path)

    sign_in reviewer
    allow(Setting).to receive(:can_view_public?).and_call_original
    allow(Setting).to receive(:can_view_private?).and_call_original
    allow(Setting).to receive(:can_view_public?).with(1910).and_return(false)
    allow(Setting).to receive(:can_view_private?).with(1910).and_return(false)
    expect(Census1910Record).not_to receive(:find)
    put path
    expect(response).to redirect_to(root_path)
    post bulk_review_census_records_path(**schedule)
    expect(response).to redirect_to(root_path)
    expect(record.reload).not_to be_reviewed
  end
end
