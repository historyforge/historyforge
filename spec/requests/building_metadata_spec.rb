# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building search metadata', type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings

  let(:origin) { 'https://history.example.test:8443' }
  let(:building) { create(:building, :reviewed, name: 'Cedar House') }
  let(:canonical_url) { "#{origin}#{building_path(building)}" }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('BASE_URL').and_return(origin)
    set_census_publication(1910, public: true, private: false)
    set_census_publication(1920, public: true, private: false)
    set_census_publication(1930, public: false, private: true)
    set_census_publication(1940, public: false, private: false)
  end

  it 'uses one canonical Place and keeps address Place distinct from installation Locality' do
    building.address.update!(house_number: '14', prefix: nil, name: 'Oak', suffix: 'St',
                             city: 'Historic Village', postal_code: '14850')
    host! 'preview.example.test'

    page = building_page(utm_source: 'search', people: 1910)

    expect(page.css('link[rel="canonical"]').map { |tag| tag['href'] }).to eq([canonical_url])
    data = JSON.parse(metadata_script(page).text)
    expect(data).to include(
      '@context' => 'https://schema.org',
      '@type' => 'Place',
      '@id' => "#{canonical_url}#building",
      'url' => canonical_url,
      'mainEntityOfPage' => canonical_url,
      'identifier' => building.id.to_s,
      'name' => 'Cedar House',
      'address' => {
        '@type' => 'PostalAddress', 'streetAddress' => '14 Oak St',
        'addressLocality' => 'Historic Village', 'postalCode' => '14850'
      },
      'geo' => { '@type' => 'GeoCoordinates', 'latitude' => building.lat.to_f, 'longitude' => building.lon.to_f }
    )
    expect(data['description']).to eq(page.at_css('#building-summary').text)
    expect(page.css('head meta[name="description"]').map { |tag| tag['content'] }).to eq([data['description']])
  end

  it 'omits geo with an incomplete coordinate pair' do
    building.update!(lat: nil)

    data = JSON.parse(metadata_script(building_page).text)

    expect(data).not_to have_key('geo')
  end

  it 'keeps script-closing text within the JSON-LD script and preserves the plain text description' do
    prose = 'Remembered as </script><script id="metadata-probe">Cedar House</script>.'
    building.update!(year_earliest: nil, year_latest: nil, stories: nil, building_type_ids: [],
                     frame_type_id: nil, lining_type_id: nil, architects: [],
                     description: "<p>#{CGI.escapeHTML(prose)}</p>")

    page = building_page
    script = metadata_script(page)

    expect(script.text).not_to include('</script>')
    expect(page.at_css('#metadata-probe')).to be_nil
    expect(JSON.parse(script.text)['description']).to eq(prose)
    expect(page.at_css('head meta[name="description"]')['content']).to eq(prose)
  end

  it 'uses only readable Person IDs for household links and keeps API details out of citation generation' do
    person = create(:person)
    row = create(:census1910_record, building:, locality: building.locality, person:, reviewed_at: Time.current,
                                    street_house_number: '12', street_name: 'Oak')
    url = "#{origin}#{polymorphic_path(row)}"
    queries = []
    listener = ->(event) { queries << event.payload.fetch(:sql) }
    page = ActiveSupport::Notifications.subscribed(listener, 'sql.active_record') { building_page }

    expect(JSON.parse(metadata_script(page).text).fetch('subjectOf')).to eq([
      { '@type' => 'CreativeWork', '@id' => "#{url}#census-record", 'url' => url, 'name' => '1910 census record' }
    ])
    expect(page.at_css("#building-census-1910 a[href='#{person_path(person)}']")).to be_present
    expect(queries.grep(/FROM "people"/)).to contain_exactly(a_string_starting_with('SELECT "people"."id" FROM'))

    get api_v1_building_path(building)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch('census_observations').sole).to include(
      'source_url' => url, 'person_url' => "#{origin}#{person_path(person)}", 'recorded_address' => row.street_address.squish
    )
  end

  it 'does not look up people for unfiltered citations when no households are displayed' do
    row = create(:census1910_record, person: create(:person), building:, locality: building.locality, reviewed_at: Time.current)
    queries = []
    listener = ->(event) { queries << event.payload.fetch(:sql) }
    page = ActiveSupport::Notifications.subscribed(listener, 'sql.active_record') { building_page(people: 1920) }

    expect(page.at_css('#building-census-1910')).to be_nil
    expect(JSON.parse(metadata_script(page).text).fetch('subjectOf').pluck('url')).to eq(["#{origin}#{polymorphic_path(row)}"])
    expect(queries.grep(/FROM "people"/)).to be_empty
  end

  it 'matches the public API citations independently of viewer filters and omits restricted evidence' do
    visible = [resident(1910, 'Clara'), resident(1910, 'Julia'), resident(1920, 'Clara')]
    resident(1910, 'Clara', reviewed_at: nil)
    resident(1930, 'Clara')
    resident(1940, 'Clara')
    author = create(:active_user)
    narrative = Narrative.create!(buildings: [building], created_by: author, reviewed_at: Time.current,
                                  story: 'Reviewed narrative', sources: 'Public source')
    Narrative.create!(buildings: [building], created_by: author, story: 'Draft narrative', sources: 'Draft source')
    audio = Audio.create!(buildings: [building], created_by: author, reviewed_at: Time.current,
                          remote_url: 'https://media.example.test/recording.mp3')
    Audio.create!(buildings: [building], created_by: author, remote_url: 'https://media.example.test/draft.mp3')
    video = Video.create!(buildings: [building], created_by: author, reviewed_at: Time.current,
                          remote_url: 'https://media.example.test/recording.mp4')
    photo = Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(buildings: [building], created_by: author, reviewed_at: Time.current,
                         file: { io: file, filename: 'favicon.png', content_type: 'image/png' })
    end

    page = building_page(people: 1910, peopleParams: { first_name_eq: 'Clara' })
    data = JSON.parse(metadata_script(page).text)

    expect(page.css('#building-census-1910 a[href^="/census/"]').map { |tag| tag['href'] })
      .to eq([polymorphic_path(visible.first)])
    expect(page.at_css('#building-census-1920')).to be_nil
    expect(data['description']).to include('2 residents in 1910', '1 resident in 1920')
    citations = [
      *visible.map { |record| ['CreativeWork', "#{origin}#{polymorphic_path(record)}"] },
      ['CreativeWork', "#{origin}#{building_narrative_path(building, narrative)}"],
      ['ImageObject', "#{origin}#{building_photograph_path(building, photo)}"],
      ['AudioObject', "#{origin}#{building_audio_path(building, audio)}"],
      ['VideoObject', "#{origin}#{building_video_path(building, video)}"]
    ]
    expect(data.fetch('subjectOf').pluck('@type', 'url')).to match_array(citations)

    get api_v1_building_path(building)
    expect(response).to have_http_status(:ok)
    payload = response.parsed_body
    expect(payload.fetch('description')).to eq(data.fetch('description'))
    api_citation_urls = payload.fetch('census_observations').pluck('source_url') +
                        payload.fetch('source_links').pluck('url') + payload.fetch('media_links').pluck('url')
    expect(api_citation_urls).to match_array(data.fetch('subjectOf').pluck('url'))
  end

  it 'keeps the canonical link but suppresses metadata for a signed-in reader' do
    row = resident(1930, 'Private')
    sign_in create(:administrator)

    page = building_page

    expect(page.at_css("#building-census-1930 a[href='#{polymorphic_path(row)}']")).to be_present
    expect(page.css('head link[rel="canonical"]').map { |tag| tag['href'] }).to eq([canonical_url])
    expect(page.css('script[type="application/ld+json"], head meta[name="description"]')).to be_empty
  end

  def building_page(**query)
    get building_path(building, **query)
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  def metadata_script(page)
    scripts = page.css('script[type="application/ld+json"]')
    expect(scripts.size).to eq(1)
    expect(scripts.first.parent.name).to eq('head')
    scripts.first
  end

  def resident(year, first_name, reviewed_at: Time.current)
    create(:"census#{year}_record", building:, locality: building.locality, first_name:, reviewed_at:)
  end
end
