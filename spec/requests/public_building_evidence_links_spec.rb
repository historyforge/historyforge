# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public Building API evidence links', type: :request do
  include CensusPublicationSettings

  around do |example|
    previous = ENV['BASE_URL']
    ENV['BASE_URL'] = 'https://history.example.test'
    example.run
  ensure
    ENV['BASE_URL'] = previous
  end

  it 'links reviewed combination evidence to guest-readable records and rendered summary sections' do
    set_census_publication(1910, public: true)
    set_census_publication(1920, public: true)
    set_census_publication(1930, public: false, private: true)
    locality = create(:locality)
    joined = create(:building, :reviewed, locality:, name: 'Joined Dwelling')
    transition = { locality:, combined_into: joined, combined_year: 1920 }
    north = create(:building, :reviewed, **transition, name: 'North Dwelling')
    south = create(:building, :reviewed, **transition, name: 'South Dwelling')
    draft = create(:building, **transition, name: 'Draft Dwelling')
    person = create(:person, first_name: 'Clara', last_name: 'Bell')
    north_row = resident(1910, north, 'Clara', house_number: '4', person:)
    south_row = resident(1910, south, 'Mabel', house_number: '6')
    # The first published year auto-generates a Person. Later years require matching.
    generated = Person.find(south_row.reload.person_id)
    expect(generated.first_name).to eq('Mabel')
    joined_row = resident(1920, joined, 'Edith', house_number: '8')
    resident(1910, draft, 'Draft Building Resident', house_number: '10')
    resident(1920, joined, 'Draft Census Resident', house_number: '8', reviewed_at: nil)
    resident(1930, joined, 'Private Schedule Resident', house_number: '8')

    author = create(:active_user)
    published = { created_by: author, buildings: [joined], reviewed_at: Time.current }
    narrative = create(:narrative, **published.merge(buildings: [joined, north]), people: [person],
                                   story: 'Story of the joined dwellings', sources: 'Community archive')
    photo = Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(**published, caption: 'Dwelling photograph',
                                      file: { io: file, filename: 'favicon.png', content_type: 'image/png' })
    end
    audio = Audio.create!(**published, caption: 'Dwelling interview')
    video = Video.create!(**published, caption: 'Dwelling tour')
    unpublished = published.merge(reviewed_at: nil)
    create(:narrative, **unpublished, story: 'Draft story', sources: 'Draft source')
    Audio.create!(**unpublished, caption: 'Draft interview')

    get api_v1_building_path(joined)
    expect(response).to have_http_status(:ok)
    data = response.parsed_body
    canonical = "https://history.example.test#{building_path(joined)}"
    expect(data).to include('id' => joined.id, 'canonical_url' => canonical)
    predecessors = data.fetch('predecessors')
    expect(predecessors).to eq([north, south].map do |building|
      { 'building_id' => building.id, 'canonical_url' => "https://history.example.test#{building_path(building)}",
        'transition_type' => 'combination', 'effective_year' => 1920 }
    end)
    predecessors.zip([north, south]).each do |link, building|
      expect(visit_evidence(link.fetch('canonical_url'), building_path(building)).text).to include(building.name)
    end
    expect(data.fetch('summary')).to include('1 resident in 1920', 'North Dwelling', 'South Dwelling')

    observations = data.fetch('census_observations')
    expect(observations.pluck('year', 'record_id', 'origin_building_id', 'recorded_address')).to eq([
      [1910, north_row.id, north.id, '4 Oak St'],
      [1910, south_row.id, south.id, '6 Oak St'],
      [1920, joined_row.id, joined.id, '8 Oak St']
    ])
    expect(observations.pluck('person_url')).to eq([
      "https://history.example.test#{person_path(person)}", "https://history.example.test#{person_path(generated)}", nil
    ])
    observations.zip([north_row, south_row, joined_row]).each do |observation, row|
      document = visit_evidence(observation.fetch('source_url'), polymorphic_path(row))
      expect(document.text).to include(row.first_name)
      expect(document.at_css("a[href='#{building_path(row.building_id)}']")).to be_present
    end
    [person, generated].zip(observations).each do |resident, observation|
      expect(visit_evidence(observation.fetch('person_url'), person_path(resident)).text).to include(resident.name)
    end

    source = data.fetch('source_links').sole
    expect(source.values_at('type', 'id')).to eq(['narrative', narrative.id])
    source_page = visit_evidence(source.fetch('url'), building_narrative_path(joined, narrative))
    expect(source_page.text).to include('Story of the joined dwellings', 'Community archive')
    media = data.fetch('media_links')
    expect(media.pluck('type', 'id')).to eq([['photograph', photo.id], ['audio', audio.id], ['video', video.id]])
    media.zip([photo, audio, video]).each do |link, asset|
      expect(visit_evidence(link.fetch('url'), polymorphic_path([joined, asset])).text).to include(asset.caption)
    end

    anchors = %w[building-details building-census-1910 building-census-1920]
    expect(data.fetch('summary_source_links').pluck('url')).to eq(anchors.map { |id| "#{canonical}##{id}" })
    page = visit_evidence(data.fetch('summary_source_links').first.fetch('url'), building_path(joined))
    anchors.each { |id| expect(page.at_css("##{id}")).to be_present }
    expect(page.at_css('#building-census-1910').text).to include('Clara', 'Mabel')
    expect(page.at_css('#building-census-1920').text).to include('Edith')
    expect(page.text).not_to include(
      'Draft Building Resident', 'Draft Census Resident', 'Private Schedule Resident', 'Draft story', 'Draft interview'
    )
  end

  def resident(year, building, first_name, house_number:, reviewed_at: Time.current, **attributes)
    create(
      :"census#{year}_record", building:, locality: building.locality, reviewed_at:, first_name:, last_name: 'Bell',
                               street_house_number: house_number, street_name: 'Oak', street_suffix: 'St', **attributes
    )
  end

  def visit_evidence(url, expected_path)
    uri = URI.parse(url)
    expect(uri.origin).to eq('https://history.example.test')
    expect(uri.path).to eq(expected_path)
    get uri.request_uri
    expect(response).to have_http_status(:ok)
    response.parsed_body
  end
end
