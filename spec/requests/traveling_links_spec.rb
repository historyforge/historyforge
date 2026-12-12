# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Traveling links', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:reviewer) do
    create(:active_user).tap { |user| user.add_role Role.find_by(name: 'reviewer') }
  end
  let(:person) { create(:person, first_name: 'Elizabeth', last_name: 'Chen') }
  let(:census_record) do
    create(:census1910_record, first_name: 'Lizzie', middle_name: nil, last_name: 'Chen', age: 24).tap do |record|
      record.update_column(:reviewed_at, Time.current)
    end
  end

  before do
    allow(Setting).to receive(:can_view_public?).and_call_original
    allow(Setting).to receive(:can_view_public?).with(1910).and_return(true)
    allow(Setting).to receive(:can_people_public?).and_return(true)
  end

  def census_selection(record = census_record)
    { census_year: record.year, census_id: record.id }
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

  it 'carries a person to a census record and saves the association only on confirmation' do
    sign_in reviewer

    get person_path(person)
    expect(traveling_link_buttons).to include('Use this person for linking')
    expect(traveling_link_forms.first.ancestors('.person-actions')).not_to be_empty

    post traveling_link_path, params: { person_id: person.id }, headers: { 'Referer' => person_url(person) }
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

    patch traveling_link_path, params: pair, headers: { 'Referer' => polymorphic_url(census_record) }
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(polymorphic_path(census_record))
    expect(census_record.reload.person).to eq(person)
    expect(person.reload.birth_year).to eq(1886)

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
    census_record.update_column(:created_by_id, operator.id)
    sign_in operator

    post traveling_link_path, params: { person_id: person.id }
    patch traveling_link_path, params: pair

    expect(census_record.reload.person).to eq(person)
  end

  it 'keeps the person available for another census record and shows the latest saved link' do
    sign_in reviewer
    next_record = create(:census1910_record, first_name: 'Beth', middle_name: nil, last_name: 'Chen')
    next_record.update_column(:reviewed_at, Time.current)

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
end
