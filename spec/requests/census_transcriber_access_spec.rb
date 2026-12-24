# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census transcriber access', type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings

  let(:owner) { create(:census_taker) }
  let(:other_transcriber) { create(:census_taker) }

  before { set_census_publication(1910, public: true) }

  it 'lets another transcriber read a draft but reserves edits for its owner before and after review' do
    record = create(:census1910_record, created_by: owner, first_name: 'Clara', last_name: 'Bell')
    path = census1910_record_path(record)
    guest = open_session
    guest.get path
    expect(guest.response).to have_http_status(:redirect)
    expect(URI.parse(guest.response.location).path).to eq(root_path)

    sign_in other_transcriber
    get path
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('h1').text).to include('Clara')
    patch path, params: { census_record: { first_name: 'Unauthorized' } }
    expect(response).to redirect_to(root_path)
    expect(record.reload).to have_attributes(first_name: 'Clara', reviewed_at: nil)
    sign_out other_transcriber

    sign_in owner
    patch path, params: { census_record: { first_name: 'Claire' } }
    expect(response).to redirect_to(path)
    expect(record.reload).to have_attributes(first_name: 'Claire', reviewed_at: nil)
    sign_out owner

    reviewer = create(:active_user)
    reviewer.add_role(Role.find_by(name: 'reviewer'))
    sign_in reviewer
    put reviewed_census_record_path(year: 1910, id: record.id)
    expect(response).to redirect_to(path)
    expect(record.reload.reviewed_by).to eq(reviewer)
    sign_out reviewer

    guest.get path
    expect(guest.response).to have_http_status(:ok)
    expect(guest.response.parsed_body.at_css('h1').text).to include('Claire')

    sign_in other_transcriber
    patch path, params: { census_record: { first_name: 'Unauthorized' } }
    expect(response).to redirect_to(root_path)
    expect(record.reload).to have_attributes(first_name: 'Claire', reviewed_by: reviewer)
    sign_out other_transcriber

    sign_in owner
    patch path, params: { census_record: { first_name: 'Clarissa' } }
    expect(response).to redirect_to(path)
    expect(record.reload).to have_attributes(first_name: 'Clarissa', reviewed_by: reviewer)
  end

  it 'permits generating a person from an owned row and protects another transcriber’s link' do
    record = create(:census1910_record, created_by: owner)
    action = make_person_census_record_path(year: 1910, id: record.id)

    sign_in other_transcriber
    expect { put action }.not_to change(Person, :count)
    expect(response).to redirect_to(root_path)
    expect(record.reload.person_id).to be_nil
    sign_out other_transcriber

    sign_in owner
    expect { put action }.to change(Person, :count).by(1)
    expect(response).to redirect_to(census1910_record_path(record))
    expect(record.reload.person).to have_attributes(first_name: record.first_name, last_name: record.last_name)
  end

  it 'allows a reviewer to generate a person from a transcribed row' do
    record = create(:census1910_record, created_by: owner)
    reviewer = create(:active_user)
    reviewer.add_role(Role.find_by(name: 'reviewer'))
    sign_in reviewer

    get census1910_record_path(record)
    action = make_person_census_record_path(year: 1910, id: record.id)
    expect(response.parsed_body.at_css("form[action='#{action}']")).to be_present

    expect { put action }.to change(Person, :count).by(1)
    expect(response).to redirect_to(census1910_record_path(record))
    expect(record.reload.person).to have_attributes(first_name: record.first_name, last_name: record.last_name)
  end
end
