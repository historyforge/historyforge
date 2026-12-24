# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Traveling links', type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings
  include CensusRegistryFixture

  let(:reviewer) do
    create(:active_user).tap { |user| user.add_role Role.find_by(name: 'reviewer') }
  end
  let(:person) { create(:person, first_name: 'Elizabeth', last_name: 'Chen') }
  let!(:earlier_record) { create(:census1900_record, person:, age: 18) }
  let(:census_record) do
    create(:census1910_record, first_name: 'Lizzie', middle_name: nil, last_name: 'Chen', age: 24)
  end

  before do
    set_census_publication(1910, public: true, private: true)
    sign_in reviewer
    publish(census_record)
    sign_out reviewer
  end

  def publish(record)
    put reviewed_census_record_path(**record.census_definition.route_options, id: record.id)
    expect(response).to have_http_status(:redirect)
    expect(record.reload.reviewed_by).to eq(reviewer)
    record
  end

  def census_selection(record = census_record)
    { census_definition_id: record.census_definition.id, census_id: record.id }
  end

  def pair(person_record = person, census = census_record)
    census_selection(census).merge(person_id: person_record.id)
  end

  def traveling_link_buttons
    traveling_link_forms.css('button').map { |button| button.text.squish }
  end

  def traveling_link_forms
    Nokogiri::HTML(response.body).css("form[action='#{traveling_link_path}']")
  end

  def traveling_link_panel
    Nokogiri::HTML(response.body).at_css('aside[aria-label="Traveling link"]')
  end

  def traveling_form(label)
    traveling_link_forms.find { |form| form.at_css('button').text.squish.start_with?(label) }
  end

  def submit_traveling_form(form, referer: nil)
    expect(form['method']).to eq('post')
    fields = form.css('input[type="hidden"][name]').to_h { |input| [input['name'], input['value']] }
    headers = referer ? { 'Referer' => referer } : {}
    post form['action'], params: fields, headers:
  end

  it 'carries a person to a census record and saves the association only on confirmation' do
    sign_in reviewer

    get person_path(person)
    expect(traveling_link_buttons).to include('Use this person for linking')
    expect(traveling_link_forms.first.ancestors('.person-actions')).not_to be_empty

    submit_traveling_form(traveling_form('Use this person for linking'), referer: person_url(person))
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(person_path(person))

    get polymorphic_path(census_record)
    expect(traveling_link_panel.text).to include(person.name, 'Selected')
    confirmation = traveling_link_forms.find { |form| form.at_css('input[name="_method"][value="patch"]') }
    expect(confirmation.ancestors('aside[aria-label="Traveling link"]')).not_to be_empty
    expect(confirmation.at_css('button').text).to include('Link', 'Lizzie', 'Elizabeth')
    expect(confirmation['data-turbo-confirm']).to include('Lizzie', 'Elizabeth')
    pair.each do |name, value|
      expect(confirmation.at_css("input[name='#{name}']")['value']).to eq(value.to_s)
    end
    expect(census_record.reload.person_id).to be_nil

    submit_traveling_form(confirmation, referer: polymorphic_url(census_record))
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(polymorphic_path(census_record))
    expect(census_record.reload.person).to eq(person)
    expect(person.reload.birth_year).to eq(1884)
    expect(person.localities).to include(earlier_record.locality, census_record.locality)
    expect(person.variant_names.map(&:name)).to include(census_record.name)
    expect(person.audit_logs.where(message: "Connected to 1910 Census Record for #{census_record.name}").count).to eq(1)

    follow_redirect!
    expect(traveling_link_panel.text).to include('Lizzie', 'Elizabeth', 'Saved')
    expect(traveling_link_panel.at_css('input[name="_method"][value="patch"]')).to be_nil
    expect(traveling_link_buttons).to include('Clear')
    expect(traveling_link_buttons).not_to include('Use this census record for linking')
  end

  it 'carries a census record to a person and preserves saved links when starting over or clearing the panel' do
    sign_in reviewer
    next_person = create(:person, first_name: 'Robert', last_name: 'Owens')

    get polymorphic_path(census_record)
    expect(traveling_link_buttons).to include('Use this census record for linking')

    post traveling_link_path, params: census_selection, headers: { 'Referer' => polymorphic_url(census_record) }
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(polymorphic_path(census_record))

    get person_path(person)
    expect(traveling_link_panel.text).to include('Lizzie', 'Selected')
    expect(traveling_link_panel.at_css('input[name="_method"][value="patch"]')).to be_present
    expect(traveling_link_buttons).to include(a_string_including('Link', 'Lizzie', 'Elizabeth'))

    patch traveling_link_path, params: pair, headers: { 'Referer' => person_url(person) }
    expect(response).to have_http_status(:see_other)
    expect(census_record.reload.person).to eq(person)

    post traveling_link_path, params: { person_id: next_person.id }, headers: { 'Referer' => person_url(next_person) }
    follow_redirect!
    expect(traveling_link_panel.text).to include(next_person.name, 'Selected')
    expect(traveling_link_panel.text).not_to include('Lizzie')
    expect(census_record.reload.person).to eq(person)

    delete traveling_link_path, headers: { 'Referer' => person_url(next_person) }
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(person_path(next_person))
    follow_redirect!
    expect(traveling_link_panel).to be_nil
    expect(census_record.reload.person).to eq(person)
  end

  it 'lets an operator who can edit both records confirm a link' do
    operator = create(:census_taker)
    operator.add_role Role.find_by(name: 'person record editor')
    draft = create(:census1910_record, created_by: operator, first_name: 'Lizzie', last_name: 'Chen')
    sign_in operator

    get polymorphic_path(draft)
    submit_traveling_form(traveling_form('Use this census record for linking'))
    get person_path(person)
    submit_traveling_form(traveling_form('Link'))

    expect(draft.reload).to have_attributes(person:, reviewed_at: nil)
  end

  it 'keeps the person available for another census record and shows the latest saved link' do
    sign_in reviewer
    next_record = publish(create(:census1910_record, first_name: 'Beth', middle_name: nil, last_name: 'Chen'))

    post traveling_link_path, params: { person_id: person.id }
    patch traveling_link_path, params: pair
    get polymorphic_path(next_record)
    expect(traveling_link_buttons).to include(a_string_including('Link', 'Beth', 'Elizabeth'))

    patch traveling_link_path, params: pair(person, next_record)
    follow_redirect!
    expect(traveling_link_panel.text).to include('Beth', 'Elizabeth', 'Saved')
    expect(traveling_link_panel.text).not_to include('Lizzie')
    expect(census_record.reload.person).to eq(person)
    expect(next_record.reload.person).to eq(person)
  end

  it 'refuses to carry or link records for users with read access alone' do
    sign_in create(:active_user)

    get person_path(person)
    expect(traveling_link_buttons).not_to include('Use this person for linking')
    get polymorphic_path(census_record)
    expect(traveling_link_buttons).not_to include('Use this census record for linking')

    post traveling_link_path, params: { person_id: person.id }
    post traveling_link_path, params: census_selection
    get person_path(person)
    expect(traveling_link_panel).to be_nil

    patch traveling_link_path, params: pair
    expect(census_record.reload.person_id).to be_nil
  end

  it 'rejects a confirmation form after the carried person changes' do
    sign_in reviewer
    next_person = create(:person)

    post traveling_link_path, params: { person_id: person.id }
    post traveling_link_path, params: { person_id: next_person.id }
    patch traveling_link_path, params: pair

    expect(census_record.reload.person_id).to be_nil
  end

  it 'does not overwrite an association saved after the census record was carried' do
    sign_in reviewer
    existing_person = create(:person)

    post traveling_link_path, params: { person_id: person.id }
    census_record.update!(person: existing_person)
    patch traveling_link_path, params: pair

    expect(census_record.reload.person).to eq(existing_person)
  end

  it 'hides a carried Census record after publication access is revoked and rejects the open confirmation' do
    sign_in reviewer
    get polymorphic_path(census_record)
    submit_traveling_form(traveling_form('Use this census record for linking'))
    get person_path(person)
    stale_confirmation = traveling_form('Link')
    expect(stale_confirmation).to be_present

    set_census_publication(1910, public: false, private: false)

    get person_path(person)
    expect(traveling_link_panel).to be_nil
    submit_traveling_form(stale_confirmation)
    expect(response).to redirect_to(root_path)
    expect(census_record.reload.person_id).to be_nil
  end

  it 'rejects obsolete year-only and unregistered schedule submissions' do
    sign_in reviewer
    post traveling_link_path, params: { person_id: person.id }

    [{ census_year: 1910 }, { census_definition_id: 'unregistered' }].each do |schedule|
      patch traveling_link_path, params: { **schedule, census_id: census_record.id, person_id: person.id }
      expect(response).to redirect_to(root_path)
      expect(census_record.reload.person_id).to be_nil
    end
  end

  it 'keeps colliding Census IDs within their selected survey and rejects an old confirmation' do
    original_year = Census1940Record.year
    state = register_state_census(year: 1910)
    Census1940Record.year = state.year
    federal = create(:census1910_record, first_name: 'Federal')
    state_record = create(:census1940_record, id: federal.id, first_name: 'State')
    state_path = census_record_path(**state.route_options, id: state_record.id)
    sign_in reviewer

    get state_path
    submit_traveling_form(traveling_form('Use this census record for linking'))
    expect(response).to redirect_to(state_path)
    get person_path(person)
    state_confirmation = traveling_form('Link')
    expect(state_confirmation.at_css('button').text).to include('State')
    expect(state_confirmation.at_css('input[name="census_definition_id"]')['value']).to eq(state.id)

    get polymorphic_path(federal)
    submit_traveling_form(traveling_form('Use this census record for linking'))
    submit_traveling_form(state_confirmation)
    expect(state_record.reload.person_id).to be_nil
    expect(federal.reload.person_id).to be_nil

    get state_path
    submit_traveling_form(traveling_form('Use this census record for linking'))
    get person_path(person)
    submit_traveling_form(traveling_form('Link'))
    expect(response).to redirect_to(state_path)
    expect(state_record.reload.person).to eq(person)
    expect(federal.reload.person_id).to be_nil
    follow_redirect!
    expect(traveling_link_panel.at_css("a[href='#{state_path}']")).to be_present
    expect(traveling_link_panel.text).to include('Saved')
  ensure
    Census1940Record.year = original_year
  end
end
