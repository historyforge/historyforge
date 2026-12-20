# frozen_string_literal: true

require 'rails_helper'

RSpec.describe PublicBuildingSerializer do
  let(:building) { Building.new(id: 42, name: 'Cedar House') }
  let(:origin) { 'https://history.example/archive' }
  let(:url_options) { { host: 'history.example', protocol: 'https', script_name: '/archive' } }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('BASE_URL').and_return(nil)
  end

  it 'represents public building facts without editorial fields' do
    locality = Locality.new(id: 5, name: 'Town of Ithaca')
    current = address(10, '16', 'Oak', 1930, is_primary: true)
    earliest = address(11, '2', 'Ash', 1880)
    undated = address(9, '4', 'Ash', nil)
    later = address(12, '14', 'Oak', 1900)
    building.assign_attributes(
      addresses: [current, earliest, undated, later], locality:,
      lat: 42.5, lon: -76.5, year_earliest: 1848, year_earliest_circa: true, year_latest_circa: true,
      building_type_ids: [1], frame_type_id: 1, lining_type_id: 2, stories: 1.5,
      architects: [Architect.new(name: 'William Henry Miller')],
      description: '<p>Authored description.</p>', notes: 'Private notes',
      investigate: true, investigate_reason: 'Private investigation', annotations_legacy: 'Private annotation',
      created_by_id: 10, reviewed_by_id: 20, reviewed_at: Time.current,
    )

    result = serializer.serializable_hash

    expect(result.keys).to contain_exactly(
      :id, :name, :canonical_url, :summary, :summary_source_links, :description, :primary_address,
      :historical_addresses, :locality, :building_types, :construction, :coordinates, :predecessors,
      :successors, :census_observations, :source_links, :media_links,
    )
    expect(result).to include(
      id: 42,
      name: 'Cedar House',
      canonical_url: "#{origin}/buildings/42",
      primary_address: { street_address: '16 Oak St', place: 'Ithaca', postal_code: '14850', as_of_year: 1930 },
      historical_addresses: [
        { street_address: '14 Oak St', place: 'Ithaca', postal_code: '14850', as_of_year: 1900 },
        { street_address: '2 Ash St', place: 'Ithaca', postal_code: '14850', as_of_year: 1880 },
        { street_address: '4 Ash St', place: 'Ithaca', postal_code: '14850', as_of_year: nil },
      ],
      locality: { id: 5, name: 'Town of Ithaca' },
      building_types: [{ id: 1, name: 'Public' }],
      construction: {
        stories: 1.5, frame: 'Wood', lining: 'Brick', architects: ['William Henry Miller'],
        built_year: 1848, built_circa: true, demolished_year: nil, demolished_circa: true, demolished: true,
      },
      coordinates: { latitude: 42.5, longitude: -76.5 },
    )
    expect(result[:summary]).to include('built circa 1848', 'demolished in an unknown year')
    expect(result[:summary]).not_to include('<')
    expect(result[:description]).to eq(result[:summary])
    expect(result.to_json).not_to include('Private notes', 'Private investigation', 'Private annotation')
  end

  it 'uses the plain-text authored description for a sparse record without a generated summary' do
    building.assign_attributes(lat: 42.5, description: '<p>A <strong>brief</strong> history &amp; map.</p>')

    result = serializer.serializable_hash

    expect(result).to include(
      summary: nil,
      summary_source_links: [],
      description: 'A brief history & map.',
      primary_address: nil,
      historical_addresses: [],
      locality: nil,
      building_types: [],
      coordinates: nil,
      predecessors: [],
      successors: [],
      census_observations: [],
      source_links: [],
      media_links: [],
    )
    expect(result[:construction]).to include(
      stories: nil, frame: nil, lining: nil, architects: [], built_year: nil, demolished_year: nil, demolished: nil,
    )
  end

  it 'uses the first recorded address when no legacy address is marked primary' do
    building.name = ''
    building.addresses = [address(11, '2', 'Ash', nil), address(12, '14', 'Oak', 1900)]

    expect(serializer.serializable_hash).to include(
      name: '2 Ash St',
      primary_address: { street_address: '2 Ash St', place: 'Ithaca', postal_code: '14850', as_of_year: nil },
      historical_addresses: [
        { street_address: '14 Oak St', place: 'Ithaca', postal_code: '14850', as_of_year: 1900 },
      ],
    )
  end

  it 'serializes both sides of a readable split and omits an unreadable successor' do
    predecessor = create(:building, :reviewed)
    successor = create(:building, :reviewed, locality: predecessor.locality, parent: predecessor, hive_year: 1920)
    create(:building, locality: predecessor.locality, parent: predecessor, hive_year: 1930)
    predecessor_evidence = Buildings::LoadEvidence.new(building: predecessor, user: nil)
    successor_evidence = Buildings::LoadEvidence.new(building: successor, user: nil)
    earlier = serializer(predecessor, evidence: predecessor_evidence)
    later = serializer(successor, evidence: successor_evidence)

    expect(earlier.successors.sole).to eq(
      building_id: successor.id, canonical_url: later.canonical_url, transition_type: 'split', effective_year: 1920,
    )
    expect(later.predecessors.sole).to eq(
      building_id: predecessor.id, canonical_url: earlier.canonical_url, transition_type: 'split', effective_year: 1920,
    )
  end

  it 'keeps supplied combination evidence tied to each earlier dwelling and census year' do
    north = Building.new(id: 50, name: 'North Dwelling')
    south = Building.new(id: 51, name: 'South Dwelling')
    north_row = census_row(1910, 1, north, family_id: '7', street_house_number: '4', street_name: 'Oak',
                                           street_suffix: 'St')
    south_row = census_row(1910, 2, south, family_id: '7', street_house_number: '6', street_name: 'Oak',
                                           street_suffix: 'St')
    joined_row = census_row(1920, 1, building)
    evidence = supplied_evidence(
      census_observations: [joined_row, south_row, north_row, north_row].map { |record| observation(record) },
      incoming_history: [history_link(south, building, 'combination', 1920),
                         history_link(north, building, 'combination', 1920)],
    )
    expect(Buildings::FindResidents).not_to receive(:call)
    expect(building).not_to receive(:incoming_history)

    representation = serializer(evidence:)
    result = representation.serializable_hash

    predecessors = [50, 51].map do |id|
      { building_id: id, canonical_url: "#{origin}/buildings/#{id}", transition_type: 'combination', effective_year: 1920 }
    end
    expect(result[:predecessors]).to eq(predecessors)
    observations = [
      { year: 1910, record_id: 1, source_url: "#{origin}/census/us/1910/1", origin_building_id: 50,
        recorded_address: '4 Oak St', person_url: nil },
      { year: 1910, record_id: 2, source_url: "#{origin}/census/us/1910/2", origin_building_id: 51,
        recorded_address: '6 Oak St', person_url: nil },
      { year: 1920, record_id: 1, source_url: "#{origin}/census/us/1920/1", origin_building_id: 42,
        recorded_address: nil, person_url: nil },
    ]
    expect(result[:census_observations]).to eq(observations)
    expect(result[:summary]).to include(
      '1 resident in 1920', 'predecessor called North Dwelling, with 1 resident in 1910',
      'predecessor called South Dwelling, with 1 resident in 1910',
    )
    local_links = [
      { label: 'Building details', url: '#building-details' },
      { label: '1910 census', url: '#building-census-1910' },
      { label: '1920 census', url: '#building-census-1920' },
    ]
    expect(representation.summary_source_links(local: true)).to eq(local_links)
    expect(result[:summary_source_links]).to eq(local_links.map do |link|
      link.merge(url: "#{result[:canonical_url]}#{link[:url]}")
    end)
  end

  it 'orders successor links by effective year and building ID with undated links last' do
    undated = Building.new(id: 49)
    earlier = Building.new(id: 54)
    first_at_later_year = Building.new(id: 51)
    last_at_later_year = Building.new(id: 52)
    evidence = supplied_evidence(outgoing_history: [
                                   history_link(building, undated, 'split', nil),
                                   history_link(building, last_at_later_year, 'split', 1920),
                                   history_link(building, earlier, 'split', 1910),
                                   history_link(building, first_at_later_year, 'split', 1920),
                                 ])

    links = serializer(evidence:).serializable_hash.fetch(:successors)

    expect(links.pluck(:building_id, :effective_year)).to eq([[54, 1910], [51, 1920], [52, 1920], [49, nil]])
    expect(links.last).to eq(
      building_id: 49, canonical_url: "#{origin}/buildings/49", transition_type: 'split', effective_year: nil,
    )
  end

  it 'preserves the census source when People is hidden or a Person is outside the supplied evidence' do
    person = Person.new(id: 91)
    visible_row = census_row(1910, 1, building, person_id: person.id)
    missing_row = census_row(1910, 2, building, person_id: 92)
    evidence = supplied_evidence(
      census_observations: [observation(visible_row), observation(missing_row)],
      people_by_id: { person.id => person },
    )

    visible = serializer(evidence:).serializable_hash.fetch(:census_observations)
    hidden = serializer(evidence:, people_visible: false).serializable_hash.fetch(:census_observations)

    expect(visible.pluck(:person_url)).to eq(["#{origin}/people/91", nil])
    expect(hidden).to eq(visible.map { |entry| entry.merge(person_url: nil) })
  end

  it 'uses the configured canonical origin for building, Person, and source URLs' do
    allow(ENV).to receive(:[]).with('BASE_URL').and_return('http://canonical.example:4000')
    person = build_stubbed(:person, id: 91)
    record = census_row(1910, 1, building, person_id: person.id)
    evidence = supplied_evidence(census_observations: [observation(record)], people_by_id: { person.id => person })
    person_representation = PersonSerializer.new(person, census_records: [], census_households: {}, url_options:)

    result = serializer(evidence:).serializable_hash
    configured_origin = 'http://canonical.example:4000/archive'

    expect(result[:canonical_url]).to eq("#{configured_origin}/buildings/42")
    expect(result[:census_observations].sole).to include(
      person_url: person_representation.canonical_url,
      source_url: "#{configured_origin}/census/us/1910/1",
    )
  end

  it 'links only the narratives and media readable through the supplied guest evidence' do
    dwelling = create(:building, :reviewed)
    author = create(:active_user)
    narrative = create(
      :narrative, created_by: author, buildings: [dwelling], story: 'Public story', sources: 'Public source',
                  reviewed_at: Time.current,
    )
    create(:narrative, created_by: author, buildings: [dwelling], story: 'Private story', sources: 'Private source')
    photo = Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(
        created_by: author, buildings: [dwelling], caption: 'Public photograph', reviewed_at: Time.current,
        file: { io: file, filename: 'favicon.png', content_type: 'image/png' },
      )
    end
    audio = create(:audio, created_by: author, buildings: [dwelling], reviewed_at: Time.current)
    video = create(:video, created_by: author, buildings: [dwelling], reviewed_at: Time.current)
    create(:audio, created_by: author, buildings: [dwelling], reviewed_at: nil)
    evidence = Buildings::LoadEvidence.new(building: dwelling, user: nil)

    result = serializer(dwelling, evidence:).serializable_hash
    resource_url = "#{origin}/buildings/#{dwelling.id}"

    expect(result[:source_links]).to match([
                                             a_hash_including(type: 'narrative', id: narrative.id,
                                                              url: "#{resource_url}/narratives/#{narrative.id}"),
                                           ])
    expect(result[:media_links]).to contain_exactly(
      a_hash_including(type: 'photograph', id: photo.id, url: "#{resource_url}/photographs/#{photo.id}"),
      a_hash_including(type: 'audio', id: audio.id, url: "#{resource_url}/audios/#{audio.id}"),
      a_hash_including(type: 'video', id: video.id, url: "#{resource_url}/videos/#{video.id}"),
    )
  end

  def serializer(raw_building = building, evidence: supplied_evidence, people_visible: true)
    described_class.new(raw_building, evidence:, url_options:, people_visible:)
  end

  def supplied_evidence(**overrides)
    fields = {
      census_observations: [], incoming_history: [], outgoing_history: [],
      people_by_id: {}, narratives: [], photos: [], audios: [], videos: [],
    }
    instance_double(Buildings::LoadEvidence, **fields.merge(overrides))
  end

  def address(id, number, street, year, is_primary: false)
    Address.new(id:, house_number: number, name: street, suffix: 'St', city: 'Ithaca', postal_code: '14850', year:,
                is_primary:)
  end

  def census_row(year, id, dwelling, **attributes)
    build_stubbed(:"census#{year}_record", id:, building_id: dwelling.id, locality: nil, **attributes)
  end

  def observation(record)
    Buildings::LoadEvidence::CensusObservation.new(record:)
  end

  def history_link(predecessor, successor, transition_type, effective_year)
    Buildings::HistoryLink.new(predecessor:, successor:, transition_type:, effective_year:)
  end
end
