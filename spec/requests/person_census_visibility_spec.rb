# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census record visibility on Person pages', type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings

  let(:person) { create(:person) }
  let(:locality) { create(:locality) }
  let!(:public_record) { census_record(1910, person, reviewed: true) }
  let!(:unreviewed_record) { census_record(1920, person, reviewed: false) }
  let!(:private_record) { census_record(1930, person, reviewed: true) }
  let!(:public_relative) { census_record(1910, create(:person), reviewed: true) }
  let!(:unreviewed_relative) { census_record(1910, create(:person), reviewed: false) }
  let!(:relative_of_unreviewed_record) { census_record(1920, create(:person), reviewed: true) }
  let!(:private_relative) { census_record(1930, create(:person), reviewed: true) }

  before do
    set_census_publication(1910, public: true)
    set_census_publication(1920, public: true)
    set_census_publication(1930, public: false, private: true)
  end

  def census_record(year, linked_person, reviewed:)
    relation_to_head = linked_person == person ? 'Head' : 'Boarder'
    create(:"census#{year}_record", locality:, relation_to_head:, person: linked_person,
                                   reviewed_at: reviewed ? Time.current : nil)
  end

  def photograph(author:, **attributes)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(people: [person], created_by: author, **attributes,
                         file: { io: file, filename: 'favicon.png', content_type: 'image/png' })
    end
  end

  def expect_visibility(records:, relatives:)
    get person_path(person)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('.person-census').text).not_to include('Matching tables')
    expect(page.at_css('button[aria-controls="person-census-table"]').text).to eq('Table')
    entries = page.css('.person-census-entry')
    expect(entries.map { |entry| entry.at_css('time')['datetime'] }).to eq(records.map { |record| record.year.to_s })
    expect(entries.map { |entry| entry.at_css('a:contains("View census record")')['href'] })
      .to eq(records.map { |record| polymorphic_path(record) })
    entries.zip(records).each do |entry, record|
      expected_household = relatives.select { |relative| relative.year == record.year }
      expect(entry.css('details a').map { |link| link['href'] })
        .to match_array(expected_household.map { |relative| person_path(relative.person_id) })
    end
    table_view = page.at_css('#person-census-table')
    comparison, *household_tables = table_view.css('table')
    expect(comparison.css('tbody a').map { |link| link['href'] })
      .to eq(records.map { |record| polymorphic_path(record) })
    expect(table_view.css('h3').map(&:text))
      .to eq(relatives.map(&:year).uniq.sort.map { |year| "Linked household members in the #{year} census" })
    expect(household_tables.flat_map { |table| table.css('tbody a').map { |link| link['href'] } })
      .to match_array(relatives.map { |relative| person_path(relative.person_id) })

    [public_record, unreviewed_record, private_record].each do |record|
      get polymorphic_path(record)
      if records.include?(record)
        expect(response).to have_http_status(:ok)
      else
        expect(response).to redirect_to(root_path)
      end
    end
  end

  it 'shows guests only reviewed records from public years' do
    expect_visibility(records: [public_record], relatives: [public_relative])
  end

  it 'links census table addresses to readable building records' do
    address = '731 Lake Rd'
    building = create(:building, :reviewed, locality:)
    public_record.update!(building:, street_house_number: '731', street_name: 'Lake', street_suffix: 'Rd')
    unreviewed_record.update!(reviewed_at: Time.current, street_house_number: '723', street_name: 'Lake',
                              street_suffix: 'Rd')

    get person_path(person)
    expect(response).to have_http_status(:ok)
    table = Nokogiri::HTML(response.body).at_css('#person-census-table table')
    link = table.at_css("tbody a[href='#{building_path(building)}']")
    expect(link).to have_attributes(text: address)
    expect(table.at_css('tbody tr:last-child td:nth-child(4)').inner_html).to eq('723 Lake Rd')

    building.update!(reviewed_at: nil)
    get person_path(person)
    expect(response).to have_http_status(:ok)
    table = Nokogiri::HTML(response.body).at_css('#person-census-table table')
    expect(table.css('tbody td').map(&:text)).to include(address)
    expect(table.at_css("tbody a[href='#{building_path(building)}']")).to be_nil
  end

  it 'shows reviewed attachments alongside visible census evidence' do
    author = create(:active_user)
    narrative = Narrative.create!(created_by: author, people: [person], story: 'A family history',
                                  sources: 'City directory')
    video = Video.create!(created_by: author, people: [person], caption: 'An interview')

    get person_path(person)
    expect(response.body).not_to include('A family history', 'An interview')

    narrative.update!(reviewed_at: Time.current)
    get person_path(person)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('.person-census .person-census-entry')).to be_present
    expect(page.at_css('.person-associated-content').text).to include('A family history')
    expect(page.at_css('.person-associated-content').text).not_to include('An interview')

    narrative.update!(reviewed_at: nil)
    video.update!(reviewed_at: Time.current)
    get person_path(person)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('.person-census .person-census-entry')).to be_present
    expect(page.at_css('.person-associated-content').text).to include('An interview')
    expect(page.at_css('.person-associated-content').text).not_to include('A family history')
  end

  it 'sizes the compact photo gallery using only the photos the visitor can read' do
    author = create(:active_user)
    public_photos = [1900, 1910, 1920].map do |year|
      photograph(author:, reviewed_at: Time.current, caption: "Photo from #{year}", date_year: year.to_s)
    end
    draft = photograph(author:, caption: 'Draft photograph', date_year: '1890')

    get person_path(person)
    gallery = Nokogiri::HTML(response.body).at_css('.person-associated-content .person-record-grid')
    expect(gallery['data-columns']).to eq('3')
    expect(gallery.css('figure').map { |figure| figure['id'] }).to eq(public_photos.map { |photo| "photo_#{photo.id}" })

    sign_in create(:administrator)
    get person_path(person)
    gallery = Nokogiri::HTML(response.body).at_css('.person-associated-content .person-record-grid')
    expect(gallery['data-columns']).to eq('4')
    expect(gallery.css('figure').first['id']).to eq("photo_#{draft.id}")
  end

  it 'sizes the census-card grid using the census years available to the visitor' do
    two_more_appearances = Array.new(2) { census_record(1910, person, reviewed: true) }

    get person_path(person)
    grid = Nokogiri::HTML(response.body).at_css('.person-census-entries')
    expect(grid['data-columns']).to eq('3')
    expect(grid.css('a:contains("View census record")').map { |link| link['href'] })
      .to eq([public_record, *two_more_appearances].map { |record| polymorphic_path(record) })

    sign_in create(:active_user)
    get person_path(person)
    grid = Nokogiri::HTML(response.body).at_css('.person-census-entries')
    expect(grid['data-columns']).to eq('4')
    expect(grid.css('.person-census-entry time').map(&:text)).to eq(%w[1910 1910 1910 1930])
  end

  it 'shows signed-in readers reviewed records from public and private years' do
    sign_in create(:active_user)

    expect_visibility(records: [public_record, private_record], relatives: [public_relative, private_relative])
  end

  it 'offers possible census matches only to visitors who can edit the Person' do
    candidate = create(:census1910_record, first_name: person.first_name, last_name: person.last_name,
                       sex: person.sex, locality:, person_id: nil)

    get person_path(person)
    expect(response.body).not_to include('Possible Census Records')

    sign_in create(:administrator)
    get person_path(person)

    page = Nokogiri::HTML(response.body)
    form = page.at_css("form[action='#{polymorphic_path(candidate)}']")
    expect(form.at_css('input[name="census_record[person_id]"]')['value']).to eq(person.id.to_s)
    expect(form.at_css('input[name="context"]')['value']).to eq('person')
  end

  it 'shows a person editor candidate records they can read without offering unauthorized Match forms' do
    editor = create(:active_user)
    editor.add_role(Role.find_by(name: 'person record editor'))
    visible = matching_candidate(1910, reviewed_at: Time.current)
    hidden_draft = matching_candidate(1910, created_by: create(:census_taker))
    set_census_publication(1940, public: false, private: false)
    hidden_schedule = matching_candidate(1940, reviewed_at: Time.current)

    sign_in editor
    get person_path(person)
    expect(response).to have_http_status(:ok)
    page = response.parsed_body
    expect(page.at_css("a[href='#{polymorphic_path(visible)}']")).to be_present
    expect(page.at_css("form[action='#{polymorphic_path(visible)}']")).to be_nil
    [hidden_draft, hidden_schedule].each do |record|
      href = polymorphic_path(record)
      expect(page.at_css("a[href='#{href}'], form[action='#{href}']")).to be_nil
    end

    patch polymorphic_path(visible), params: { context: 'person', census_record: { person_id: person.id } }
    expect(response).to redirect_to(root_path)
    expect(visible.reload.person_id).to be_nil
  end

  it 'lets a census taker who edits People submit the rendered Match form for their own Census row' do
    operator = create(:census_taker)
    operator.add_role(Role.find_by(name: 'person record editor'))
    set_census_publication(1850, public: true)
    own_row = matching_candidate(1850, created_by: operator, occupation: 'Clerk', family_id: '1',
                                      county: 'Tompkins', state: 'New York', page_number: 1, line_number: 1)
    other_row = matching_candidate(1910, created_by: create(:census_taker))
    sign_in operator

    get person_path(person)
    expect(response).to have_http_status(:ok)
    page = response.parsed_body
    other_path = polymorphic_path(other_row)
    expect(page.at_css("a[href='#{other_path}']")).to be_present
    expect(page.at_css("form[action='#{other_path}']")).to be_nil
    form = page.at_css("form[action='#{polymorphic_path(own_row)}']")
    expect(form).to be_present
    headers = form.ancestors('table').first.css('thead th').map { |header| header.text.squish }
    cells = form.ancestors('tr').first.css('td').map { |cell| cell.text.squish }
    expect(cells.size).to eq(headers.size)
    values = headers.zip(cells).to_h
    relation_header = headers.grep(/\ARelation/).sole
    expect(values).to include('Year' => '1850', relation_header => '', 'Marriage' => '', 'Occupation' => 'Clerk')
    inputs = form.css('input[type="hidden"][name]').to_h { |input| [input['name'], input['value']] }
    expect(inputs.fetch('_method')).to eq('patch')

    post form['action'], params: Rack::Utils.parse_nested_query(inputs.to_query)
    expect(response).to redirect_to(person_path(person))
    expect(own_row.reload.person).to eq(person)

    patch other_path, params: { context: 'person', census_record: { person_id: person.id } }
    expect(response).to redirect_to(root_path)
    expect(other_row.reload.person_id).to be_nil
  end

  it 'preserves a link made after opening the Person page Match form' do
    sign_in create(:administrator)
    row = matching_candidate(1910)
    get person_path(person)
    form = response.parsed_body.at_css("form[action='#{polymorphic_path(row)}']")
    expect(form).to be_present
    fields = form.css('input[type="hidden"][name]').to_h { |input| [input['name'], input['value']] }
    first_match = create(:person)
    row.update!(person: first_match)

    post form['action'], params: Rack::Utils.parse_nested_query(fields.to_query)

    expect(response).to redirect_to(polymorphic_path(row))
    expect(row.reload.person).to eq(first_match)
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts').text).to include('already linked to a person')
  end

  it 'includes unreviewed records and their relatives for users who can read them' do
    sign_in create(:census_taker)

    expect_visibility(
      records: [public_record, unreviewed_record, private_record],
      relatives: [public_relative, unreviewed_relative, relative_of_unreviewed_record, private_relative]
    )
  end

  def matching_candidate(year, **attributes)
    create(:"census#{year}_record", first_name: person.first_name, last_name: person.last_name,
                                   sex: person.sex, locality:, **attributes)
  end
end
