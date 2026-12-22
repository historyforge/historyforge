# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census household matching', type: :request do
  include Devise::Test::IntegrationHelpers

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
  let(:suggestion_sections) { Nokogiri::HTML(response.body).css('section[aria-label="Person match suggestions"]') }

  before do
    allow(Setting).to receive(:can_view_public?).and_call_original
    allow(Setting).to receive(:can_view_public?).with(1910).and_return(true)
    allow(Setting).to receive(:can_view_public?).with(1920).and_return(true)

    source_anchor = create(:census1910_record, locality:, person: anchor, first_name: 'Robert',
                           middle_name: nil, last_name: 'Chen')
    @later_anchor = create(:census1920_record, locality:, person: anchor,
                           first_name: 'Robert', middle_name: nil, last_name: 'Chen')
    @appearance = create(:census1920_record, locality:, person: candidate, first_name: 'Elizabeth',
                         middle_name: nil, last_name: 'Morales', sex: 'F', age: 34, relation_to_head: 'Daughter')
    @record = create(:census1910_record, locality:, first_name: 'Elizabeth', middle_name: nil, last_name: 'Chen',
                     sex: 'F', age: 24, relation_to_head: 'Daughter')
    [source_anchor, @later_anchor, @appearance, @record].each do |row|
      row.update_column(:reviewed_at, Time.current)
    end
    sign_in reviewer
  end

  it 'shows name and household matches together and saves a confirmed match without changing the existing link' do
    other_locality = create(:locality)
    existing_record = create(:census1910_record, locality: other_locality, person: candidate, family_id: 2,
                             dwelling_number: 2, first_name: 'Elizabeth', middle_name: nil, last_name: 'Morales',
                             sex: 'F', age: 24, relation_to_head: 'Boarder')
    existing_record.update_column(:reviewed_at, Time.current)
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

    form = candidate_item.at_css("form[action='#{polymorphic_path(@record)}']")
    expect(form).to be_present
    expect(form.at_css('input[name="_method"]')['value']).to eq('patch')
    expect(form.at_css('input[type="submit"]')['value']).to eq('Match!')
    expect(form['data-turbo-confirm']).to include(CensusRecords::DisplayFields.new(@record).name, candidate.name)
    person_id = form.at_css('input[type="hidden"][name="census_record[person_id]"]')['value']
    expect(person_id).to eq(candidate.id.to_s)
    expect(@record.reload.person_id).to be_nil

    patch form['action'], params: { census_record: { person_id: } }

    expect(response).to redirect_to(polymorphic_path(@record))
    expect(@record.reload.person).to eq(candidate)
    expect(existing_record.reload.person).to eq(candidate)
  end

  it 'keeps a surname-only suggestion without stating the surname or small birth-year agreement' do
    person = create(:person, first_name: 'Martha', last_name: 'Westover', sex: 'F', birth_year: 1883)
    record = create(:census1910_record, first_name: 'Ellen', middle_name: nil, last_name: 'Westover', sex: 'F', age: 24)
    record.update_column(:reviewed_at, Time.current)

    get polymorphic_path(record)

    item = suggestion_sections.first.at_css('.list-group-item')
    expect(item.at_css(".match-suggestion-person a[href='#{person_path(person)}']")).to be_present
    expect(item.text).not_to include('Same surname only', 'Birth years within 3 years')
  end

  it 'shows the uncommon name and the birth-year gap only to users who can review matches' do
    person = create(:person, first_name: 'Prudencia', last_name: 'Hawkwell', sex: 'F', birth_year: 1876)
    record = create(:census1910_record, first_name: 'Prudencia', middle_name: nil, last_name: 'Hawkwell', sex: 'F', age: 24)
    record.update_column(:reviewed_at, Time.current)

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
    name_match.update_column(:birth_year, nil)
    allow(Setting).to receive(:can_view_public?).with(1920).and_return(false)
    allow(Setting).to receive(:can_view_private?).and_call_original
    allow(Setting).to receive(:can_view_private?).with(1920).and_return(false)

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
end
