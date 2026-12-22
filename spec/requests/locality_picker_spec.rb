# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Header locality picker' do
  it 'omits locality controls on a single-locality site' do
    create(:locality)

    get root_path
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('[data-locality-picker]')).to be_nil

    get picker_localities_path(return_to: root_path)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('turbo-frame#header-locality-picker form')).to be_nil
  end

  it 'switches a locality from an explicit record URL and preserves its grid context' do
    previous = create(:locality)
    selected = create(:locality)
    record = create(:census1910_record, locality: previous, reviewed_at: Time.current)
    navigation = { results: '1', s: { last_name_eq: 'Smith' }, sort: { '0' => { colId: 'age', sort: 'desc' } } }
    record_path = census_record_path(year: 1910, id: record.id, navigation:)
    locality_record = census_record_path(year: 1910, id: record.id, locality_slug: previous.slug, navigation:)
    get locality_record

    get picker_localities_path(return_to: locality_record)
    form = response.parsed_body.at_css("form[action='#{set_locality_path(selected)}']")
    expect(form.at_css('input[name="return_to"]')['value']).to eq(record_path)

    put set_locality_path(selected), params: { return_to: locality_record }
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(record_path)
    follow_redirect!
    expect(response).to have_http_status(:ok)

    get picker_localities_path(return_to: record_path)
    expect(response.parsed_body.at_css('[aria-current="true"]').text.strip).to eq("#{selected.short_name} (current)")
  end

  it 'accepts only local paths as return destinations' do
    locality = create(:locality)
    external = 'https://other.example/people/1'
    [external, '//other.example/people/1', 'people/1'].each do |return_to|
      get picker_localities_path(return_to:)
      expect(response).to have_http_status(:bad_request)
    end

    put set_locality_path(locality), params: { return_to: external }, headers: { 'Referer' => external }
    expect(response).to redirect_to(root_path)
    put reset_localities_path, params: { return_to: external }, headers: { 'Referer' => external }
    expect(response).to redirect_to(root_path)
  end
end
