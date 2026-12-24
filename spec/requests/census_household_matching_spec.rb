# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census household matching', type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings

  let(:reviewer) do
    create(:active_user).tap do |user|
      user.add_role Role.find_by(name: 'reviewer')
      user.add_role Role.find_by(name: 'editor')
    end
  end
  let(:locality) { create(:locality) }
  let(:anchor) { create(:person, first_name: 'Robert', last_name: 'Chen') }
  let(:candidate) { create(:person, first_name: 'Elizabeth', last_name: 'Morales', sex: 'F') }
  let!(:name_match) { create(:person, first_name: 'Elizabeth', last_name: 'Chen', sex: 'F', birth_year: 1886) }

  before do
    set_census_publication(1910, public: true, private: true)
    set_census_publication(1920, public: true, private: true)
    sign_in reviewer

    household = { locality:, ward: 1, enum_dist: '8', page_number: 3, page_side: 'A',
                  family_id: '7', dwelling_number: '11', middle_name: nil }
    head = { person: anchor, first_name: 'Robert', last_name: 'Chen', relation_to_head: 'Head', line_number: 1 }
    source_anchor = create(:census1910_record, **household, **head)
    @later_anchor = create(:census1920_record, **household, **head)
    @appearance = create(:census1920_record, **household, person: candidate, first_name: 'Elizabeth',
                         last_name: 'Morales', sex: 'F', age: 34, relation_to_head: 'Daughter', line_number: 2)
    @record = create(:census1910_record, **household, first_name: 'Elizabeth', last_name: 'Chen',
                     sex: 'F', age: 24, relation_to_head: 'Daughter', line_number: 2)
    [source_anchor, @later_anchor, @appearance, @record].each { |row| publish(row) }
  end

  it 'shows name and household matches together and saves a confirmed match without changing the existing link' do
    other_locality = create(:locality)
    existing_record = create(:census1910_record, locality: other_locality, person: candidate, family_id: 2,
                             dwelling_number: 2, first_name: 'Elizabeth', middle_name: nil, last_name: 'Morales',
                             sex: 'F', age: 24, relation_to_head: 'Boarder')
    publish(existing_record)
    candidate.update!(birth_year: 1878, is_birth_year_estimated: false)

    get polymorphic_path(@record)

    expect(response).to have_http_status(:ok)
    expect(suggestion_sections.size).to eq(1)
    items = suggestion_sections.first.css('.list-group-item')
    expect(items.size).to eq(2)
    name_item = items.find { |item| item.at_css(".match-suggestion-person a[href='#{person_path(name_match)}']") }
    expect(name_item).to be_present
    expect(name_item.at_css('.match-suggestion-person').text.squish).to eq("#{name_match.name} (b. 1886)")
    expect(name_item.text).not_to include('Birth years agree')
    expect(name_item.at_css('form')['data-turbo-confirm']).to include(CensusRecords::DisplayFields.new(@record).name, name_match.name)
    candidate_item = items.find { |item| item.at_css(".match-suggestion-person a[href='#{person_path(candidate)}']") }
    expect(candidate_item).to be_present
    expect(candidate_item.at_css('.match-suggestion-person').text.squish).to eq("#{candidate.name} (b. 1878)")
    links = candidate_item.css('a').to_h { |link| [link['href'], link.text.squish] }
    expect(links).to include(
      person_path(candidate) => candidate.name,
      person_path(anchor) => anchor.name,
      polymorphic_path(@later_anchor) => '1920 census',
      polymorphic_path(@appearance) => @appearance.name
    )
    expect(candidate_item.at_css('.match-suggestion-household').text.squish).to start_with('Household via')
    expect(candidate_item.text).to include('Matching given or middle name or nickname', 'Different surname on the linked census record',
                                           'Birth years differ by 8 years')
    existing_link = candidate_item.at_css("a[href='#{polymorphic_path(existing_record)}']")
    expect(existing_link).to be_present
    expect(existing_link.text.squish).to eq("Elizabeth Morales (#{other_locality.name}, Boarder, age 24)")
    expect([existing_link, *existing_link.ancestors].any? { |node| node['class'].to_s.split.include?('text-danger') }).to be(true)

    [@later_anchor, @appearance, existing_record].each do |evidence|
      link = candidate_item.at_css("a[href='#{polymorphic_path(evidence)}']")
      get link['href']
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.at_css('h1').text).to include(evidence.first_name, evidence.last_name)
    end

    form = candidate_item.at_css("form[action='#{polymorphic_path(@record)}']")
    expect(form).to be_present
    expect(form.at_css('input[name="_method"]')['value']).to eq('patch')
    expect(form.at_css('input[type="submit"]')['value']).to eq('Match!')
    expect(form['data-turbo-confirm']).to include(CensusRecords::DisplayFields.new(@record).name, candidate.name)
    person_id = form.at_css('input[type="hidden"][name="census_record[person_id]"]')['value']
    expect(person_id).to eq(candidate.id.to_s)
    expect(@record.reload.person_id).to be_nil

    submit_match(form)

    expect(response).to redirect_to(polymorphic_path(@record))
    expect(@record.reload.person).to eq(candidate)
    expect(existing_record.reload.person).to eq(candidate)
    expect(candidate.reload.variant_names.map(&:name)).to include(@record.name)
    expect(candidate.localities).to include(locality, other_locality)
    expect(candidate.audit_logs.where(message: "Connected to 1910 Census Record for #{@record.name}").count).to eq(1)
  end

  it 'keeps a surname-only suggestion without stating the surname or small birth-year agreement' do
    person = create(:person, first_name: 'Martha', last_name: 'Westover', sex: 'F', birth_year: 1883)
    record = create(:census1910_record, first_name: 'Ellen', middle_name: nil, last_name: 'Westover', sex: 'F', age: 24)
    publish(record)

    get polymorphic_path(record)

    item = suggestion_sections.first.at_css('.list-group-item')
    expect(item.at_css(".match-suggestion-person a[href='#{person_path(person)}']")).to be_present
    expect(item.text).not_to include('Same surname only', 'Birth years within 3 years')
  end

  it 'shows the uncommon name and the birth-year gap only to users who can review matches' do
    person = create(:person, first_name: 'Prudencia', last_name: 'Hawkwell', sex: 'F', birth_year: 1876)
    record = create(:census1910_record, first_name: 'Prudencia', middle_name: nil, last_name: 'Hawkwell', sex: 'F', age: 24)
    publish(record)

    get polymorphic_path(record)

    item = suggestion_sections.first.at_css('.list-group-item')
    expect(item.at_css("a[href='#{person_path(person)}']")).to be_present
    expect(item.text).to include('Uncommon full-name match', 'Birth years differ by 10 years')
    expect(item.at_css('input[type="submit"]')['value']).to eq('Match!')
    expect(record.reload.person_id).to be_nil

    sign_out reviewer
    sign_in create(:active_user)
    get polymorphic_path(record)

    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css('section[aria-label="Person match suggestions"]')).to be_nil
  end

  it 'omits the suggestion when its census evidence is in an unavailable year' do
    name_match.update!(birth_year: nil)
    get polymorphic_path(@record)
    expect(suggestion_sections.first.at_css("a[href='#{polymorphic_path(@appearance)}']")).to be_present
    set_census_publication(1920, public: false, private: false)

    get polymorphic_path(@appearance)
    expect(response).to redirect_to(root_path)

    get polymorphic_path(@record)

    expect(response).to have_http_status(:ok)
    expect(suggestion_sections.size).to eq(1)
    items = suggestion_sections.first.css('.list-group-item')
    expect(items.size).to eq(1)
    expect(items.first.at_css(".match-suggestion-person a[href='#{person_path(name_match)}']")).to be_present
    expect(items.first.at_css('.match-suggestion-person').text.squish).to eq(name_match.name)
    expect(items.first.at_css('.match-suggestion-household')).to be_nil
    expect(suggestion_sections.first.at_css("a[href='#{person_path(candidate)}']")).to be_nil
    expect(response.body).not_to include(polymorphic_path(@later_anchor), polymorphic_path(@appearance))
  end

  it 'preserves the first confirmed match when a second open form targets the same Census row' do
    get polymorphic_path(@record)
    first = match_form_for(candidate)
    stale = match_form_for(name_match)
    expect(first).to be_present
    expect(stale).to be_present

    submit_match(first)
    expect(response).to redirect_to(polymorphic_path(@record))
    expect(@record.reload.person).to eq(candidate)

    submit_match(stale)
    expect(response).to redirect_to(polymorphic_path(@record))
    expect(@record.reload.person).to eq(candidate)
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts').text).to include('already linked to a person')
  end

  it 'reports when the Person from an open Match form was deleted before submission' do
    get polymorphic_path(@record)
    form = match_form_for(name_match)
    expect(form).to be_present
    name_match.destroy!

    submit_match(form)

    expect(response).to redirect_to(polymorphic_path(@record))
    expect(@record.reload.person_id).to be_nil
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts').text).to include('selected Person record is no longer available')
  end

  it 'rejects an underscore inside a Match form Person ID' do
    get polymorphic_path(@record)
    form = match_form_for(name_match)
    expect(form).to be_present

    submit_match(form, overrides: { 'census_record[person_id]' => "0_#{name_match.id}" })

    expect(response).to redirect_to(polymorphic_path(@record))
    expect(@record.reload.person_id).to be_nil
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts').text).to include('selected Person record is no longer available')
  end

  it 'allows the reviewer to deliberately reassign and clear a linked Person from the edit form' do
    @record.update!(person: candidate)
    edit_path = edit_polymorphic_path(@record)
    [name_match.id.to_s, ''].each do |value|
      get edit_path
      form = response.parsed_body.at_css("form[action='#{polymorphic_path(@record)}']")
      person_id = form.at_css('input[name="census_record[person_id]"]')
      expect(person_id).to be_present
      submit_match(form, overrides: { person_id['name'] => value })
      expect(response).to redirect_to(polymorphic_path(@record))
      expect(@record.reload.person_id&.to_s).to eq(value.presence)
    end
  end

  it 'shows a validation error for a nonexistent Person ID on the reviewer edit form' do
    @record.update!(person: candidate, notes: 'Original notes')
    missing_id = name_match.id
    name_match.destroy!
    get edit_polymorphic_path(@record)
    form = response.parsed_body.at_css("form[action='#{polymorphic_path(@record)}']")
    person_id = form.at_css('input[name="census_record[person_id]"]')
    notes = form.at_css('textarea[name="census_record[notes]"]')
    expect(person_id['value']).to eq(candidate.id.to_s)

    submit_match(form, overrides: { person_id['name'] => missing_id.to_s, notes['name'] => 'Submitted notes' })

    expect(response).to have_http_status(:unprocessable_content)
    page = response.parsed_body
    expect(page.text).to include('does not identify an existing Person')
    expect(page.at_css('input[name="census_record[person_id]"]')['value']).to eq(missing_id.to_s)
    expect(page.at_css('textarea[name="census_record[notes]"]').text).to include('Submitted notes')
    expect(@record.reload).to have_attributes(person: candidate, notes: 'Original notes')
  end

  it 'rejects malformed Person IDs that could otherwise retain or clear the current link' do
    @record.update!(person: candidate)
    ["#{candidate.id}extra", 'nil'].each do |value|
      get edit_polymorphic_path(@record)
      form = response.parsed_body.at_css("form[action='#{polymorphic_path(@record)}']")

      submit_match(form, overrides: { 'census_record[person_id]' => value })

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body.text).to include('must be a positive whole number')
      expect(@record.reload.person).to eq(candidate)
    end
  end

  def publish(record)
    put reviewed_census_record_path(**record.census_definition.route_options, id: record.id)
    expect(response).to redirect_to(polymorphic_path(record))
    expect(record.reload.reviewed_by).to eq(reviewer)
  end

  def suggestion_sections
    response.parsed_body.css('section[aria-label="Person match suggestions"]')
  end

  def match_form_for(person)
    suggestion_sections.css('form').find do |form|
      form.at_css("input[name='census_record[person_id]'][value='#{person.id}']")
    end
  end

  def submit_match(form, overrides: {})
    expect(form['method']).to eq('post')
    fields = form.css('input[type="hidden"][name]').to_h { |input| [input['name'], input['value']] }
    post form['action'], params: Rack::Utils.parse_nested_query(fields.merge(overrides).to_query)
  end
end
