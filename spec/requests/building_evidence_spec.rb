# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Evidence on building detail pages', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:locality) { create(:locality) }
  let(:building) { create(:building, :reviewed, locality:) }

  before do
    allow(Setting).to receive(:can_view_public?).and_return(false)
    allow(Setting).to receive(:can_view_public?).with(1910).and_return(true)
    allow(Setting).to receive(:can_view_private?).and_return(false)
    allow(Setting).to receive(:can_view_private?).with(1920).and_return(true)
  end

  it 'shows contribution links only when the visitor can create the corresponding records' do
    contribution_paths = [
      new_building_photograph_path(building),
      new_building_audio_path(building),
      new_building_video_path(building),
      new_building_narrative_path(building),
    ]

    get building_path(building)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.css('button').map(&:text)).not_to include('Add Media')
    expect(page.css('a').map { |link| link['href'] } & contribution_paths).to be_empty
    expect(page.at_css("#main-header a[href='#{new_user_session_path}']")['rel']).to eq('nofollow')

    sign_in create(:active_user)
    get building_path(building)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.css('button').map(&:text)).to include('Add Media')
    expect(page.css('a').map { |link| link['href'] }).to include(*contribution_paths)
  end

  context 'with census records from public, private, and disabled years' do
    let(:reader) { create(:active_user) }
    let!(:public_record) { resident(1910, 'Public Resident') }
    let!(:private_record) { resident(1920, 'Private Resident') }
    let!(:disabled_record) { resident(1930, 'Disabled Resident') }
    let!(:own_record) { resident(1910, 'Own Draft', reviewed_at: nil, created_by: reader) }
    let!(:unreviewed_record) { resident(1910, 'Another Draft', reviewed_at: nil) }

    it 'shows guests reviewed evidence from public years' do
      expect_evidence building, visible: [public_record],
                                hidden: [private_record, disabled_record, own_record, unreviewed_record]
    end

    it 'includes an ordinary signed-in reader’s own drafts and reviewed evidence from private years' do
      sign_in reader

      expect_evidence building, visible: [public_record, private_record, own_record],
                                hidden: [disabled_record, unreviewed_record]
    end

    it 'includes other drafts for a privileged reader within the enabled years' do
      sign_in create(:census_taker)

      expect_evidence building, visible: [public_record, private_record, own_record, unreviewed_record],
                                hidden: [disabled_record]
    end
  end

  it 'returns Forge markers only for buildings a signed-in viewer can open' do
    viewer = create(:active_user)
    reviewed = create(:building, :reviewed, locality:)
    own = create(:building, locality:, created_by: viewer)
    hidden = create(:building, locality:, created_by: create(:active_user))
    sign_in viewer

    get forge_building_path(hidden, format: :json)
    expect(response).to redirect_to(root_path)
    get forge_buildings_path(format: :json)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch('buildings').pluck('id')).to contain_exactly(reviewed.id, own.id)
  end

  it 'uses the exact census ID for Forge map and resident searches when jurisdictions share a year' do
    state = CensusRegistry.for_jurisdiction('us', 1940).with(id: 'us_ny_test_1910', jurisdiction: 'us-ny', year: 1910)
    allow(CensusRegistry).to receive(:find).with(state.id).and_return(state)
    allow(CensusRegistry).to receive(:for_model).and_call_original
    allow(CensusRegistry).to receive(:for_model).with(Census1940Record).and_return(state)

    federal_record = resident(1910, 'Clara Federal')
    state_record = resident(1940, 'Clara State', id: federal_record.id)
    other_building = create(:building, :reviewed, locality:)
    resident(1910, 'Clara Federal', building: other_building)

    filters = { census: state.id, people: 1910, peopleParams: { first_name_eq: 'Clara' } }
    get forge_buildings_path(format: :json), params: filters
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch('buildings').pluck('id')).to eq([building.id])

    get forge_building_path(building, format: :json), params: filters
    expect(response).to have_http_status(:ok)
    residents = response.parsed_body.fetch('census_records').values.flatten
    expect(residents).to contain_exactly(a_hash_including('id' => state_record.id, 'jurisdiction' => 'us-ny', 'year' => 1910))

    get forge_building_path(building, format: :json), params: filters.except(:census)
    expect(response).to have_http_status(:ok)
    residents = response.parsed_body.fetch('census_records').values.flatten
    expect(residents).to contain_exactly(a_hash_including('id' => federal_record.id, 'jurisdiction' => 'us'))
  end

  it 'rejects an explicit unknown census ID even when its legacy year would be readable' do
    filters = { census: 'unknown-census', people: 1910 }

    expect { get forge_buildings_path(format: :json), params: filters }.to raise_error(ActiveRecord::RecordNotFound)
    expect { get forge_building_path(building, format: :json), params: filters }.to raise_error(ActiveRecord::RecordNotFound)
  end

  it 'applies the Forge people and peopleParams filters within readable evidence' do
    matching = resident(1910, 'Clara Weaver')
    resident(1910, 'Julia Carpenter')
    hidden = resident(1910, 'Clara Miller', reviewed_at: nil)
    resident(1920, 'Clara Taylor')

    [{ first_name_eq: 'Clara' }, { first_name_eq: 'Clara' }.to_json].each do |people_params|
      expect_evidence building, visible: [matching], hidden: [hidden],
                                params: { people: '1910', peopleParams: people_params }
    end

    expect_evidence building, visible: [], hidden: [matching], params: { people: '1920' }
  end

  it 'accepts indexed checkbox values from the Forge search' do
    matching = resident(1910, 'Clara Weaver', race: 'W')
    excluded = resident(1910, 'Julia Carpenter', race: 'B')

    expect_evidence building, visible: [matching], hidden: [excluded],
                              params: { people: '1910', peopleParams: { race_in: { '0' => 'W' } } }
  end

  it 'keeps the census evidence and links on both sides of a split within their dates and permissions' do
    allow(Setting).to receive(:can_view_public?).with(1920).and_return(true)
    predecessor = dwelling('40', 'Former')
    successor = dwelling('42', 'Later')
    successor.update!(parent: predecessor, hive_year: 1920)
    before_split = resident(1910, 'Before Split', building: predecessor, street_house_number: '15',
                                                  street_name: 'Historic', street_suffix: 'St')
    after_split = resident(1920, 'Later Predecessor', building: predecessor)
    separate = resident(1920, 'Separate Household', building: successor)

    page, = expect_evidence predecessor, visible: [before_split, after_split], hidden: [separate]
    expect(page.at_css("a[href='#{building_path(successor)}']").text).to include('Split into')

    page, = expect_evidence successor, visible: [before_split, separate], hidden: [after_split]
    expect(page.at_css("a[href='#{building_path(predecessor)}']").text).to include('Split from')
    expect(page.text).to include('15 Historic St')

    predecessor.update!(reviewed_at: nil)
    page, payload = expect_evidence successor, visible: [separate], hidden: [before_split, after_split]
    expect(page.at_css("a[href='#{building_path(predecessor)}']")).to be_nil
    expect(page.to_html).not_to include('40 Former St', '15 Historic St')
    map = JSON.parse(page.at_css('#miniforge')['data-initial-state'])
    expect(map.dig('buildings', 'buildings').pluck('id')).not_to include(predecessor.id)
    expect(payload.to_json).not_to include('40 Former St')

    predecessor.update!(reviewed_at: Time.current)
    successor.update!(reviewed_at: nil)
    page, = expect_evidence predecessor, visible: [before_split, after_split], hidden: [separate]
    expect(page.at_css("a[href='#{building_path(successor)}']")).to be_nil
    expect(page.to_html).not_to include('42 Later St')
  end

  it 'scopes narratives and media to the reader and only exposes a readable Forge photograph' do
    author = create(:active_user)
    hidden_photo = photograph('Unreviewed photograph', author:, date_year: '1900')
    Narrative.create!(created_by: author, buildings: [building], story: 'Unreviewed story', sources: 'Private source')
    Narrative.create!(created_by: author, buildings: [building], story: 'Reviewed story', sources: 'Public source',
                      reviewed_at: Time.current)
    Audio.create!(created_by: author, buildings: [building], caption: 'Unreviewed recording',
                  remote_url: 'https://example.test/recording.mp3')

    page, payload = expect_evidence building, visible: []
    expect(page.text).to include('Reviewed story')
    expect(page.text).not_to include('Unreviewed story', 'Unreviewed photograph', 'Unreviewed recording')
    expect(payload.fetch('photo')).to be_nil
    get photo_path(hidden_photo, style: 'quarter', device: 'desktop')
    expect(response).to redirect_to(root_path)

    public_photo = photograph('Reviewed photograph', author:, date_year: '1910', reviewed_at: Time.current)
    get photo_path(public_photo, style: 'quarter', device: 'desktop')
    expect(response).to have_http_status(:redirect)
    expect(URI.parse(response.location).path).to start_with('/rails/active_storage/representations/')
    page, payload = expect_evidence building, visible: []
    expect(page.text).to include('Reviewed photograph')
    expect(page.at_css("#photo_#{hidden_photo.id}")).to be_nil
    expect(payload.fetch('photo')).to eq(public_photo.id)

    sign_in author
    page, payload = expect_evidence building, visible: []
    expect(page.text).to include('Unreviewed story', 'Unreviewed photograph', 'Unreviewed recording')
    expect(payload.fetch('photo')).to eq(hidden_photo.id)
  end

  it 'links readable People in public census evidence and narratives' do
    census_person, narrative_person = create_list(:person, 2)
    record = resident(1910, 'Recorded Name')
    record.update_columns(person_id: census_person.id)
    Narrative.create!(created_by: create(:active_user), buildings: [building], people: [narrative_person],
                      story: 'Reviewed story', sources: 'Public source', reviewed_at: Time.current)
    page, = expect_evidence building, visible: [record]
    [census_person, narrative_person].each do |person|
      expect(page.at_css("a[href='#{person_path(person)}']")).to be_present
    end
  end

  it 'shows notes, investigation details, and audit history only in authorized editorial UI' do
    notes = 'Confidential building notes'
    investigation = 'Confidential investigation reason'
    audit = 'Confidential editorial audit entry'
    building.update!(reviewed_at: nil, investigate: true, investigate_reason: investigation, notes:)
    reader = create(:active_user)
    building.update!(created_by: reader)
    building.audit_logs.create!(message: audit)

    sign_in reader
    page, payload = expect_evidence building, visible: []
    expect(page.text).not_to include(notes, investigation, audit, 'Change History')
    expect(payload.to_json).not_to include(notes, investigation, audit)

    sign_out reader
    sign_in create(:builder)
    page, payload = expect_evidence building, visible: []
    expect(page.text).to include(notes, investigation, audit, 'Change History')
    expect(payload.to_json).not_to include(notes, investigation, audit)

    get forge_building_path(building, format: :json)
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(audit, 'Change History')
  end

  def expect_evidence(building, visible:, hidden: [], params: {})
    get building_path(building), params: params
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    census_links = page.css('a[href]').select { |link| link['href'].match?(%r{\A/census/us/\d+/\d+\z}) }
    expect(census_links.map { |link| link['href'] }).to match_array(visible.map { |row| polymorphic_path(row) })
    expect(page.text).not_to include(*hidden.map(&:name)) if hidden.any?

    get forge_building_path(building, format: :json), params: params
    expect(response).to have_http_status(:ok)
    payload = response.parsed_body
    expect(payload.keys).to contain_exactly(
      *%w[id name year_earliest year_latest stories street_address building_type_ids type frame lining photo architects
          census_records latitude longitude],
    )
    expect_forge_households(payload.fetch('census_records'), visible)
    [page, payload]
  end

  def expect_forge_households(households_by_year, visible)
    if visible.empty?
      expect(households_by_year).to be_nil
      return
    end

    expected_households = visible.group_by(&:year).stringify_keys.transform_values do |rows|
      rows.group_by { |row| [row.building_id, row.family_id] }.values.map { |household| household.map(&:id) }
    end
    expect(households_by_year.transform_values { |households| households.map { |rows| rows.pluck('id') } })
      .to eq(expected_households)
    residents = households_by_year.values.flatten
    expect(residents.pluck('jurisdiction', 'year', 'id')).to match_array(
      visible.map { |row| [row.census_definition.jurisdiction, row.year, row.id] },
    )
    residents.each do |row|
      expect(row.keys).to contain_exactly(*%w[id name jurisdiction year occupation race sex age relation_to_head])
    end
  end

  def resident(year, name, building: self.building, reviewed_at: Time.current, **attributes)
    first_name, last_name = name.split
    create(:"census#{year}_record", building:, locality:, first_name:, middle_name: nil, last_name:, reviewed_at:,
                                    **attributes)
  end

  def dwelling(number, street)
    address = build(:address, house_number: number, prefix: nil, name: street, suffix: 'St', city: nil)
    create(:building, :reviewed, locality:, addresses: [address])
  end

  def photograph(caption, author:, date_year:, reviewed_at: nil)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(buildings: [building], created_by: author, caption:, date_year:, reviewed_at:,
                         file: { io: file, filename: 'favicon.png', content_type: 'image/png' })
    end
  end
end
