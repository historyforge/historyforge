# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census bulk update fields', type: :request do
  include Devise::Test::IntegrationHelpers

  before do
    Setting.find_by!(key: 'add_buildings_1910').update!(value: '1')
    sign_in create(:administrator)
  end

  it 'offers persisted Census fields while leaving building creation on the transcription form' do
    get new_census_record_path(year: 1910)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('input[type="checkbox"][name="census_record[ensure_building]"]')).to be_present

    get new_census_bulk_path(year: 1910)
    expect(response).to have_http_status(:ok)
    options = response.parsed_body.css('select[name="bulk_update[field]"] option').map { |option| option['value'] }
    expect(options).to include('family_id')
    expect(options).not_to include('ensure_building')
  end

  it 'rejects the transcription-only field when posting directly to the bulk update form' do
    get new_census_bulk_path(year: 1910)
    action = response.parsed_body.at_css('form#edit_census_record')['action']

    expect do
      post action, params: { bulk_update: { field: 'ensure_building' } }
    end.not_to change(BulkUpdate, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.at_css('form#edit_census_record').text).to include("Field isn't allowed")
  end

  it 'rejects an invalid field submitted while editing a valid draft' do
    update = BulkUpdate.create!(user: create(:administrator), year: 1910, field: 'family_id', value_to: '2')

    patch census_bulk_path(year: 1910, id: update.id), params: {
      bulk_update: { field: 'ensure_building', value_from: '0', value_to: '1' }
    }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.at_css('form#edit_census_record').text).to include("Field isn't allowed")
    expect(update.reload).to have_attributes(field: 'family_id', value_from: nil, value_to: '2')
  end

  it 'lets an operator replace or cancel an invalid legacy draft without previewing it' do
    update = BulkUpdate.create!(user: create(:administrator), year: 1910,
                                field: 'family_id', value_from: '1', value_to: '2')
    update.update_column(:field, 'ensure_building')

    get edit_census_bulk_path(year: 1910, id: update.id)

    expect(response).to have_http_status(:unprocessable_content)
    form = response.parsed_body.at_css('form#edit_census_record')
    expect(form.text).to include("Field isn't allowed")
    expect(form.css('select[name="bulk_update[field]"] option').map { |option| option['value'] }).to include('family_id')
    expect(form.at_css('a[data-turbo-method="delete"]')['href']).to eq(census_bulk_path(year: 1910, id: update.id))
    replacement = form.css('input[type="hidden"][name^="bulk_update"]').to_h do |input|
      [input['name'].delete_prefix('bulk_update[').delete_suffix(']'), input['value']]
    end
    expect(replacement).to eq('value_from' => '', 'value_to' => '')

    patch form['action'], params: { bulk_update: replacement.merge('field' => 'family_id') }

    expect(response).to have_http_status(:unprocessable_content)
    expect(update.reload).to have_attributes(field: 'family_id', value_from: nil, value_to: nil)
    edit_form = response.parsed_body.at_css('form#edit_census_record')
    expect(edit_form['action']).to eq(census_bulk_path(year: 1910, id: update.id))
    expect(edit_form.at_css('input[name="bulk_update[field]"]')['value']).to eq('family_id')
    expect(edit_form.at_css('input[name="bulk_update[value_from]"]:not([type="hidden"])')).to be_present
    expect(edit_form.at_css('input[name="bulk_update[value_to]"]:not([type="hidden"])')).to be_present
  end
end
