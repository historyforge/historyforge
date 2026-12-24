# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public census record representations', type: :request do
  include CensusRegistryFixture
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings

  let(:locality) { create(:locality, short_name: 'Modern Ithaca') }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('BASE_URL').and_return('https://census.example')
  end

  CensusRegistry.all.each do |definition|
    it "publishes an attributed HTML and API representation of a #{definition.name} record" do
      record = transcribe(definition, age: 29, occupation: 'Bookkeeper')
      path = polymorphic_path(record)
      expect(path).to eq("/census/us/#{definition.year}/#{record.id}")
      expect(census_record_path(**definition.route_options, id: record.id)).to eq(path)
      canonical = "https://census.example#{path}"

      get path

      expect(response).to have_http_status(:ok)
      expect(page.at_css('title').text).to eq("Daisy Drake — #{definition.name} | HistoryForge")
      expect(canonical_url).to eq(canonical)
      description = page.at_css('meta[name="description"]')['content']
      expect(description).to include("The #{definition.name} lists Daisy Drake, age 29,",
                                     'in Ithaca, Tompkins, New York.', 'Drake’s occupation as “Bookkeeper.”')
      expect(page.at_css('.census-record-summary').text).to eq(description)
      expect(page.at_css('details summary').text).to eq('Cite this census record')
      expect(page.at_css('details p').text).to start_with("Daisy Drake — #{definition.name} |")
      expect(page.css('details a').map { |link| link['href'] }).to eq([canonical] * 4)
      expect(json_ld).to include(
        '@context' => 'https://schema.org', '@type' => 'CreativeWork', '@id' => "#{canonical}#census-record",
        'temporalCoverage' => definition.reference_date.iso8601,
        'citation' => a_hash_including('name' => definition.name)
      )
      expect(json_ld.keys).not_to include('about', 'mentions')

      get api_v1_census_record_path(**definition.route_options, id: record.id)

      expect(response).to have_http_status(:ok)
      payload = response.parsed_body
      expect(payload).to include('canonical_url' => canonical, 'summary' => description, 'name' => 'Daisy Drake')
      expect(payload.fetch('census')).to include('id' => definition.id, 'reference_date' => definition.reference_date.iso8601)
      expect(payload.dig('source', 'locator')).to include('page_number' => 2, 'line_number' => 3)
      expect(payload.dig('fields', 'occupation')).to include('value' => 'Bookkeeper', 'raw' => 'Bookkeeper')
      expect(payload.dig('fields', 'relation_to_head').present?).to eq(definition.form_fields.fields.include?(:relation_to_head))
    end
  end

  it 'offers Chicago, MLA and APA references to the HistoryForge page' do
    definition = CensusRegistry.for_jurisdiction('us', 1900)
    record = transcribe(definition)
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('APP_NAME').and_return('Tompkins HistoryForge')
    get census_record_path(**definition.route_options, id: record.id)

    citations = page.css('details [data-target="clipboard.source"]').map { |entry| entry.text.squish }
    url = canonical_url
    title = 'Daisy Drake — 1900 US Federal Census'
    expect(citations).to eq([
      "Tompkins HistoryForge. “#{title}.” Accessed [date accessed]. #{url}.",
      "“#{title}.” Tompkins HistoryForge, #{url}.",
      "#{title} [Census transcription]. (n.d.). Tompkins HistoryForge. #{url}"
    ])
    expect(page.css('details em').map(&:text)).to eq(['Tompkins HistoryForge', title])
    expect(page.at_css('details p a').text).to eq("#{title} | Tompkins HistoryForge")
    expect(page.css('details [role="tab"]').map(&:text)).to eq(['Chicago', 'MLA 9', 'APA 7'])
    expect(page.css('details .tab-pane.active').map { |panel| panel['id'] }).to eq(['census-citation-chicago'])
  end

  it 'selects recorded clues from the 1900 schedule without inferring a father’s children or who held title' do
    definition = CensusRegistry.for_jurisdiction('us', 1900)
    record = transcribe(definition, occupation: 'Manufacturer Cider', age: 68, race: 'W', sex: 'M',
                        marital_status: 'M', years_married: 42, owned_or_rented: 'O', unemployed_months: 9,
                        num_children_born: 0, num_children_alive: 0)
    record.update_columns(pob: 'New York', pob_father: 'Massachusetts', pob_mother: 'Massachusetts')

    get census_record_path(**definition.route_options, id: record.id)

    summary = page.at_css('.census-record-summary').text
    expect(summary).to include('age 68', 'head of household', 'Drake was born in New York',
                               'both of Drake’s parents were born in Massachusetts', 'Drake’s occupation as “Manufacturer Cider.”',
                               '9 months not employed', '42 years of marriage', 'an owned home')
    expect(summary).not_to include('children', 'White', 'Male', 'owned his')
  end

  it 'combines occupation, industry and work class and explains immigration in ordinary prose' do
    definition = CensusRegistry.for_jurisdiction('us', 1920)
    record = transcribe(definition, first_name: 'John', last_name: 'Poulos', occupation: 'Salesman',
                        industry: 'Grocery', employment: 'OA', year_immigrated: 1893, naturalized_alien: 'Al')
    record.update_columns(pob: 'Greece', pob_father: 'Greece', pob_mother: 'Greece')

    get census_record_path(**definition.route_options, id: record.id)

    summary = page.at_css('.census-record-summary').text
    expect(summary).to include('Poulos and both parents were born in Greece',
                               'Poulos’s occupation as “Salesman” and industry as “Grocery.”',
                               'The census lists Poulos as self-employed.',
                               'immigrated to the United States in 1893 and was listed as a noncitizen')
    expect(summary).not_to include('Own Account', 'Alien', 'response', 'immigrated from Greece')
  end

  it 'preserves raw unknown marks for 1900 education and marriage duration without treating them as quantities' do
    set_census_publication(1900, public: true)
    record = create(:census1900_record, locality:, person: create(:person), reviewed_at: Time.current,
                                       marital_status: 'M', years_married: 999, attended_school: 999)

    get polymorphic_path(record)
    expect(response).to have_http_status(:ok)
    expect(page.at_css('.census-record-summary').text).not_to include('999 years of marriage')

    get api_v1_census_record_path(**record.census_definition.route_options, id: record.id)
    expect(response).to have_http_status(:ok)
    payload = response.parsed_body
    expect(payload.fetch('summary')).not_to include('999 years of marriage')
    expect(payload.fetch('fields').fetch('years_married')).to include('raw' => 999, 'value' => 'Unknown')
    expect(payload.fetch('fields').fetch('attended_school')).to include('raw' => 999, 'value' => 'Unknown')
  end

  [
    ['Herbert H', 'Howell', 'Student', 'Ithaca College', 'Ithaca College.'],
    ['Ralph', 'Alexander', 'Teaches Mathematics', 'Night School', 'Night School.'],
    ['Paul', 'Crim', 'Machinist', 'Rock Salt Co.', 'Rock Salt Co.'],
    ['Marjorie', 'Goodman', 'Secretary', 'Grange League Federation', 'Grange League Federation.'],
    ['Daisy', 'Drake', 'McIntyre’s Lab Assistant', 'NY State Lab', 'NY State Lab.'],
  ].each do |first_name, last_name, occupation, industry, final_industry|
    it "quotes #{first_name} #{last_name}’s occupation and industry as transcribed" do
      definition = CensusRegistry.for_jurisdiction('us', 1950)
      record = transcribe(definition, first_name:, last_name:, occupation:, industry:)

      get census_record_path(**definition.route_options, id: record.id)

      summary = page.at_css('.census-record-summary').text
      expect(summary).to include(
        "The census lists #{last_name}’s occupation as “#{occupation}” and industry as “#{final_industry}”"
      )
    end
  end

  it 'omits missing work fields and keeps the recorded activity' do
    definition = CensusRegistry.for_jurisdiction('us', 1950)
    record = transcribe(definition, occupation: 'None', industry: 'NONE', activity_last_week: 'WK')

    get census_record_path(**definition.route_options, id: record.id)

    summary = page.at_css('.census-record-summary').text
    expect(summary).to include('The census reports that Drake worked the previous week.')
    expect(summary).not_to include('occupation as', 'industry as')
  end

  [
    ['Machinist', 'none', 'occupation as “Machinist.”', 'industry as'],
    ['none', 'Night School', 'industry as “Night School.”', 'occupation as'],
  ].each do |occupation, industry, recorded, omitted|
    it "quotes only the recorded work field when #{omitted.split.first} is None" do
      definition = CensusRegistry.for_jurisdiction('us', 1950)
      record = transcribe(definition, occupation:, industry:)

      get census_record_path(**definition.route_options, id: record.id)

      summary = page.at_css('.census-record-summary').text
      expect(summary).to include(recorded)
      expect(summary).not_to include(omitted)
    end
  end

  it 'summarizes historical questions only where the schedule gives them that meaning' do
    expectations = {
      1850 => [{ home_value: 1_200 }, 'real estate valued at $1,200'],
      1860 => [{ home_value: 1_200 }, 'real estate valued at $1,200'],
      1870 => [{ home_value: 1_200 }, 'real estate valued at $1,200'],
      1880 => [{ unemployed_months: 6 }, '6 months not employed'],
      1910 => [{ unemployed_weeks_1909: '8' }, '8 weeks out of work in 1909'],
      1920 => [{ year_immigrated: 1905, year_naturalized: 1911 }, 'was naturalized in 1911'],
      1930 => [{ home_value: 1_200, has_radio: true }, 'a radio in the household'],
      1940 => [{ residence_1935_town: 'Same House' }, 'the same home in 1935'],
      1950 => [{ activity_last_week: 'WK' }, 'worked the previous week']
    }
    expectations.each do |year, (attributes, expected)|
      definition = CensusRegistry.for_jurisdiction('us', year)
      record = transcribe(definition, **attributes)
      get census_record_path(**definition.route_options, id: record.id)

      summary = page.at_css('.census-record-summary').text
      expect(summary).to include(expected)
      expect(summary).not_to include('real estate') if year >= 1880
    end
  end

  it 'keeps slugs and request parameters out of canonical identity and escapes structured text' do
    definition = CensusRegistry.for_jurisdiction('us', 1910)
    record = transcribe(definition)
    record.update_columns(first_name: '</script><em>Daisy</em>')

    get census_record_path(**definition.route_options, id: record.id)
    canonical = canonical_url
    identity = json_ld.fetch('@id')

    get slugged_census_record_path(**definition.route_options, id: record.id, slug: 'daisy-drake'), params: { navigation: '1' }

    expect(response).to have_http_status(:ok)
    expect(canonical_url).to eq(canonical)
    expect(json_ld.fetch('@id')).to eq(identity)
    expect(json_ld.fetch('name')).to include('</script><em>Daisy</em>')
    expect(response.body).not_to include('</script><em>Daisy</em>')
  end

  it 'keeps public associations and locally researched details separate from census evidence' do
    definition = CensusRegistry.for_jurisdiction('us', 1850)
    person = create(:person)
    building = create(:building, :reviewed, locality:)
    record = transcribe(definition, person:, building:, street_house_number: '14', street_name: 'Research Lane')
    path = census_record_path(**definition.route_options, id: record.id)

    get path

    person_url = "https://census.example/people/#{person.id}"
    building_url = "https://census.example/buildings/#{building.id}"
    expect(json_ld).to include('about' => { '@id' => "#{person_url}#person" },
                               'mentions' => { '@id' => "#{building_url}#building" })
    expect(json_ld.fetch('description')).not_to include('Research Lane')
    expect(page.text).to include('Linked person record', 'Linked building address', 'Locality in HistoryForge')

    get api_v1_census_record_path(**definition.route_options, id: record.id)

    payload = response.parsed_body
    expect(payload.fetch('research')).to include('address' => '14 Research Lane', 'locality' => { 'id' => locality.id, 'name' => locality.short_name })
    expect(payload.dig('research', 'associations', 'person', 'url')).to eq(person_url)
    expect(payload.dig('research', 'associations', 'building', 'url')).to eq(building_url)
    expect(payload.fetch('fields').keys).not_to include('person_id', 'building_id', 'street_name', 'notes', 'foreign_born')

    building.update!(reviewed_at: nil)
    ability = Ability.new(nil)
    ability.cannot(:read, Person, id: person.id)
    allow(Ability).to receive(:new).with(nil).and_return(ability)

    get path

    expect(json_ld.keys).not_to include('about', 'mentions')
    expect(page.css('a').map { |link| link['href'] }).not_to include("/people/#{person.id}", "/buildings/#{building.id}")

    get api_v1_census_record_path(**definition.route_options, id: record.id)
    expect(response.parsed_body.dig('research', 'associations')).to eq({})
  end

  it 'preserves unknown, zero, blank and negative values and omits hidden supplemental fields' do
    definition = CensusRegistry.for_jurisdiction('us', 1950)
    record = transcribe(definition)
    record.update_columns(age: 999, birth_month: nil, seeking_work: false, activity_last_week: 'WK',
                          weeks_worked: 0, pob_father: nil, city: nil)
    api_path = api_v1_census_record_path(**definition.route_options, id: record.id)

    get api_path

    fields = response.parsed_body.fetch('fields')
    expect(fields.fetch('age')).to include('value' => 'Unknown', 'raw' => 999)
    expect(fields.fetch('birth_month')).to include('value' => nil, 'raw' => nil)
    expect(fields.fetch('seeking_work')).to include('value' => 'No', 'raw' => false)
    expect(fields.fetch('activity_last_week')).to include('value' => 'Working', 'raw' => 'WK')
    expect(fields).not_to have_key('weeks_worked')
    expect(response.parsed_body.fetch('summary')).to include("HistoryForge files this entry under #{locality.short_name}.")
    expect(response.parsed_body.fetch('summary')).not_to include('999 years', 'under one year')

    record.update_columns(age: 0, pob_father: 'New York')
    get api_path

    expect(response.parsed_body.fetch('summary')).to include('under one year')
    expect(response.parsed_body.dig('fields', 'weeks_worked')).to include('value' => 0, 'raw' => 0)
  end

  it 'uses the original schedule geography and includes the declared transcription license' do
    definition = CensusRegistry.for_jurisdiction('us', 1860)
    record = transcribe(definition, post_office: 'Ithaca', ward: nil)
    record.update_columns(first_name: nil, last_name: nil, city: nil, county: nil, state: nil)
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with('CENSUS_DATA_LICENSE_URL', '').and_return('https://census.example/terms')
    path = census_record_path(**definition.route_options, id: record.id)

    get path

    expect(response).to have_http_status(:ok)
    expect(page.at_css('.census-record-summary').text).to include('an unnamed individual')
    expect(json_ld).to include('license' => 'https://census.example/terms')
    expect(json_ld.dig('citation', 'description')).to include('Post Office Ithaca')
    expect(json_ld).not_to have_key('spatialCoverage')
  end

  it 'excludes private census details from public metadata and flags authorized private pages for no indexing' do
    definition = CensusRegistry.for_jurisdiction('us', 1940)
    record = transcribe(definition, reviewed_at: nil)
    set_census_publication(1940, public: false, private: true)
    path = census_record_path(**definition.route_options, id: record.id)

    get path
    expect(response).to redirect_to(root_path)
    expect(response.body).not_to include('Daisy Drake')

    sign_in create(:administrator)
    get path

    expect(response).to have_http_status(:ok)
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    expect(page.at_css('meta[name="description"], script[type="application/ld+json"]')).to be_nil
  end

  it 'honors the installation indexing switch on readable records' do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('DISALLOW_INDEXING').and_return('true')
    definition = CensusRegistry.for_jurisdiction('us', 1910)
    record = transcribe(definition)

    get census_record_path(**definition.route_options, id: record.id)

    expect(response).to have_http_status(:ok)
    expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    expect(json_ld.fetch('@type')).to eq('CreativeWork')
  end

  it 'uses only the fields exposed by the registered definition' do
    federal = CensusRegistry.for_jurisdiction('us', 1910)
    record = transcribe(federal, age: 29)
    stub_const('TestCensusFormFields', Class.new(CensusFormFieldConfig) do
      input :first_name
      input :last_name
      input :city
    end)
    definition = federal.with(jurisdiction: 'us-ny', id: 'us_ny_1910', name: '1910 New York Census',
                              form_fields_name: 'TestCensusFormFields')
    use_census_registry(CensusRegistry.all.excluding(federal) + [definition])

    get api_v1_census_record_path(**definition.route_options, id: record.id)

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig('census', 'id')).to eq('us_ny_1910')
    expect(response.parsed_body.fetch('canonical_url')).to eq("https://census.example/census/us-ny/1910/#{record.id}")
    expect(response.parsed_body.fetch('fields').keys).to contain_exactly('first_name', 'last_name', 'city', 'state')
    expect(response.parsed_body.fetch('summary')).not_to include('29 years')
  end

  def transcribe(definition, **attributes)
    row = definition.model.new
    defaults = {
      first_name: 'Daisy', last_name: 'Drake', city: 'Ithaca', county: 'Tompkins', state: 'New York',
      family_id: 4, page_number: 2, page_side: 'A', line_number: 3, occupation: 'None',
      post_office: 'Ithaca', dwelling_number: 3, enum_dist: '17', relation_to_head: 'Head'
    }
    row.assign_attributes(defaults.select { |field, _value| row.has_attribute?(field) }.merge(locality:, reviewed_at: Time.current, **attributes))
    row.save!
    row
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def json_ld
    JSON.parse(page.at_css('script[type="application/ld+json"]').text)
  end

  def canonical_url
    page.at_css('link[rel="canonical"]')['href']
  end
end
