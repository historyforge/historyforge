# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Header locality picker', :unverified do
  include_context 'Verified visitor'

  it 'omits locality controls on a single-locality site' do
    create(:locality)

    get root_path
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('[data-locality-picker]')).to be_nil

    get picker_localities_path(return_to: root_path)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('turbo-frame#header-locality-picker form')).to be_nil
  end

  it 'keeps the new locality when returning from a Census record to its search' do
    verify_visitor
    previous = create(:locality)
    selected = create(:locality)
    record = create(:census1910_record, locality: previous, last_name: 'Smith', reviewed_at: Time.current)
    navigation = { results: '1', s: { last_name_eq: 'Smith', locality_id_in: [previous.id, selected.id] },
                   sort: { '0' => { colId: 'age', sort: 'desc' } } }
    record_path = census_record_path(year: 1910, id: record.id, navigation:)
    locality_record = census_record_path(
      year: 1910, id: record.id, locality_slug: previous.slug, navigation: navigation.merge(locality_slug: previous.slug)
    )
    get locality_record

    get picker_localities_path(return_to: locality_record)
    form = response.parsed_body.at_css("form[action='#{set_locality_path(selected)}']")
    return_to = form.at_css('input[name="return_to"]')['value']
    put set_locality_path(selected), params: { return_to: }
    expect(response).to have_http_status(:see_other)
    follow_redirect!
    expect(response).to have_http_status(:ok)

    return_link = response.parsed_body.at_css('nav[aria-label="Record navigation"] a[rel="nofollow"]')
    criteria = request.query_parameters.fetch('navigation')
    get return_link['href'], params: { navigation: criteria }
    expect(response).to redirect_to(census_search_path(year: 1910, **navigation))
    follow_redirect!
    expect(response).to have_http_status(:ok)

    get picker_localities_path(return_to: record_path)
    expect(response.parsed_body.at_css('[aria-current="true"]').text.strip).to eq("#{selected.short_name} (current)")
    expect(return_to).to eq(record_path)
  end

  it 'keeps Show All selected when returning to a search with a stale locality in its record URL' do
    verify_visitor
    locality = create(:locality)
    create(:locality)
    record = create(:census1910_record, locality:, reviewed_at: Time.current)
    navigation = { results: '1', s: { last_name_eq: 'Smith' }, sort: { '0' => { colId: 'age', sort: 'desc' } } }
    get census_record_path(year: 1910, id: record.id, locality_slug: locality.slug)

    put reset_localities_path, params: {
      return_to: census_record_path(year: 1910, id: record.id, navigation: navigation.merge(locality_slug: locality.slug))
    }
    expect(response).to redirect_to(census_record_path(year: 1910, id: record.id, navigation:))
    follow_redirect!

    return_link = response.parsed_body.at_css('nav[aria-label="Record navigation"] a[rel="nofollow"]')
    criteria = request.query_parameters.fetch('navigation')
    get return_link['href'], params: { navigation: criteria }
    expect(response).to redirect_to(census_search_path(year: 1910, **navigation))
    follow_redirect!
    expect(response).to have_http_status(:ok)

    get picker_localities_path(return_to: census_search_path(year: 1910, **navigation))
    expect(response.parsed_body.at_css('[aria-current="true"]')).to be_nil
  end

  it 'recovers when an administrator deletes the locality selected in another session' do
    selected = create(:locality)
    replacement = create(:locality)
    create(:locality)
    picker = picker_localities_path(return_to: root_path)
    get picker
    selection = response.parsed_body.at_css("form[action='#{set_locality_path(selected)}']")
    put selection['action'], params: { return_to: selection.at_css('input[name="return_to"]')['value'] }
    expect(response).to redirect_to(root_path)
    get picker
    expect(response.parsed_body.at_css('[aria-current="true"]').text.strip).to eq("#{selected.short_name} (current)")

    administrator = create(:administrator)
    admin = open_session
    admin.post user_session_path, params: { user: { email: administrator.email, password: 'b1g_sekrit' } }
    admin.delete locality_path(selected)
    expect(admin.response).to have_http_status(:redirect)
    expect(Locality.exists?(selected.id)).to be(false)

    get root_path
    expect(response).to have_http_status(:ok)
    expect(session[:locality]).to be_nil
    get picker
    expect(response.parsed_body.at_css('[aria-current="true"]')).to be_nil
    expect(response.parsed_body.at_css("form[action='#{set_locality_path(selected)}']")).to be_nil
    selection = response.parsed_body.at_css("form[action='#{set_locality_path(replacement)}']")
    put selection['action'], params: { return_to: selection.at_css('input[name="return_to"]')['value'] }
    expect(response).to redirect_to(root_path)
    get picker
    expect(response.parsed_body.at_css('[aria-current="true"]').text.strip).to eq("#{replacement.short_name} (current)")
  end

  it 'accepts only local paths as return destinations' do
    locality = create(:locality)
    external = 'https://other.example/people/1'
    [external, '//other.example/people/1?locality_slug=old', 'people/1', '/bad%path'].each do |return_to|
      get picker_localities_path(return_to:)
      expect(response).to have_http_status(:bad_request)

      put set_locality_path(locality), params: { return_to: }, headers: { 'Referer' => external }
      expect(response).to redirect_to(root_path)
      put reset_localities_path, params: { return_to: }, headers: { 'Referer' => external }
      expect(response).to redirect_to(root_path)
    end
  end
end
