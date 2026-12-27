# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Media display', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:editor) { create(:administrator) }

  before { sign_in editor }

  it 'offers contribution forms on global and nested indexes only to authorized contributors' do
    parents = [nil, create(:building, :reviewed), create(:person)]
    routes = parents.product([Audio, Photograph, Narrative, Video]).map do |parent, model|
      resource = [parent, model].compact
      [polymorphic_path(resource), new_polymorphic_path(resource)]
    end

    sign_out editor
    routes.each do |index_path, form_path|
      get index_path
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.at_css("a[href='#{form_path}']")).to be_nil
    end

    sign_in create(:active_user)
    routes.each do |index_path, form_path|
      get index_path
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.at_css("a[href='#{form_path}']")).to be_present
    end
  end

  it 'orders linked buildings by street and house number and people by surname on both pages' do
    places = [['Oak', '3'], ['Elm', '10'], ['Elm', '2']].map do |street, number|
      create(:building, addresses: [build(:address, name: street, house_number: number, prefix: nil, suffix: 'St')])
    end
    people = [create(:person, last_name: 'West'), create(:person, last_name: 'Adams')]
    audio = Audio.create!(created_by: editor, buildings: places, people:)

    [audios_path, audio_path(audio)].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      links = response.parsed_body.css('#photograph-page a, #photographs a').map { |a| a['href'] }
      expect(links.grep(%r{^/buildings/})).to eq(places.reverse.map { |place| building_path(place) })
      expect(links.grep(%r{^/people/})).to eq(people.reverse.map { |person| person_path(person) })
    end
  end

  it 'breaks ties by ID for equally dated and undated recordings and equally weighted narratives' do
    building = create(:building)
    audios = [nil, '1900', '1900', nil].map do |year|
      Audio.create!(created_by: editor, date_type: :year, date_year: year)
    end
    stories = [2, 1, 1].map do |weight|
      create(:narrative, created_by: editor, weight:, story: 'A memory', sources: 'Diary')
    end
    building.audios = audios.reverse
    building.narratives = stories.reverse

    expect(building.audios.in_chronological_order.to_a).to eq(audios.values_at(1, 2, 0, 3))
    expect(building.narratives.reload.to_a).to eq(stories.values_at(1, 2, 0))
  end

  it 'displays photograph dates and falls back to No date for undated photographs' do
    dated = create_photograph(caption: 'Canal warehouse', date_text: 'Circa 1940')
    undated = create_photograph(caption: 'Railway platform')

    get photographs_path
    expect(index_row(dated).text).to include('Canal warehouse', 'Circa 1940')
    expect(index_row(undated).text).to include('Railway platform', 'No date')

    get photograph_path(dated)
    expect(detail.at_css('h3').text).to eq('Canal warehouse')
    expect(detail.at_css('h4').text).to eq('Circa 1940')
    expect(detail.at_css("a[href='#{edit_photograph_path(dated)}']").text).to eq('Edit Photo')
    expect(response.parsed_body.at_css('#flagModal input[name="flag[flaggable_type]"]')['value'])
      .to eq('Photograph')
    expect(response.parsed_body.at_css('#flagModal input[name="flag[flaggable_id]"]')['value'])
      .to eq(dated.id.to_s)

    building = create(:building, :reviewed)
    dated.buildings << building
    get forge_building_photograph_path(building, dated)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('.forge-open-record')['href']).to eq(building_photograph_path(building, dated))

    get photograph_path(undated)
    expect(detail.at_css('h4').text).to eq('No date')
  end

  it 'displays Untitled only in the video index and leaves unknown video dates empty' do
    titled = Video.create!(created_by: editor, caption: 'Canal opening', date_text: 'June 1940')
    untitled = Video.create!(created_by: editor)

    get videos_path
    expect(index_row(titled).text).to include('Canal opening', 'June 1940')
    expect(index_row(untitled).text).to include('Untitled')
    expect(index_row(untitled).text).not_to include('No date')

    get video_path(titled)
    expect(detail.at_css('h3').text).to eq('Canal opening')
    expect(detail.at_css('h4').text).to eq('June 1940')

    get video_path(untitled)
    expect(detail.at_css('h3, h4')).to be_nil
    expect(detail.text).not_to include('Untitled', 'No date')
  end

  it 'displays audio captions and dates when available' do
    dated = Audio.create!(created_by: editor, caption: 'Warehouse interview', date_text: 'May 1983')
    undated = Audio.create!(created_by: editor)

    get audios_path
    expect(index_row(dated).text).to include('Warehouse interview', 'May 1983')
    expect(index_row(undated).text).not_to include('Untitled', 'No date')

    get audio_path(dated)
    expect(detail.at_css('h3').text).to eq('Warehouse interview')
    expect(detail.at_css('h4').text).to eq('May 1983')

    get audio_path(undated)
    expect(detail.at_css('h3, h4')).to be_nil
    expect(detail.text).not_to include('Untitled', 'No date')
  end

  it 'keeps unreviewed recordings out of anonymous indexes and detail pages' do
    reviewed = Audio.create!(created_by: editor, caption: 'Reviewed interview', reviewed_at: Time.current)
    draft = Audio.create!(created_by: editor, caption: 'Unreviewed interview')
    sign_out editor

    get audios_path
    expect(index_row(reviewed).text).to include('Reviewed interview')
    expect(index_row(draft)).to be_nil

    get audio_path(reviewed)
    expect(detail.at_css('h3').text).to eq('Reviewed interview')
    expect(detail.css("a[href='#{edit_audio_path(reviewed)}']")).to be_empty

    get audio_path(draft)
    expect(response).to redirect_to(root_path)
  end

  it 'lets reviewers open other users’ draft media while keeping edit access restricted' do
    audio = Audio.create!(created_by: editor)
    photo = create_photograph
    video = Video.create!(created_by: editor)
    narrative = create(:narrative, created_by: editor, story: 'A draft story', sources: 'Diary')
    records = [audio, photo, video, narrative]
    reader = create(:active_user)
    reviewer = create(:active_user)
    reviewer.add_role(Role.find_by(name: 'reviewer'))

    sign_in reader
    records.each do |record|
      get polymorphic_path(record)
      expect(response).to redirect_to(root_path)
    end

    sign_out reader
    sign_in reviewer
    records.each do |record|
      get polymorphic_path(record)
      expect(response).to have_http_status(:ok)

      get edit_polymorphic_path(record)
      expect(response).to redirect_to(root_path)
    end
  end

  it 'renders building links on media indexes, detail pages, and Forge only for readers of those buildings' do
    public_building = create(:building, :reviewed)
    draft_building = create(:building)
    attributes = { buildings: [public_building, draft_building], reviewed_at: Time.current }
    audio = Audio.create!(created_by: editor, **attributes)
    video = Video.create!(created_by: editor, **attributes)
    photo = create_photograph(**attributes)
    narrative = create(:narrative, created_by: editor, story: 'A memory', sources: 'Diary', **attributes)
    paths = [
      audios_path, audio_path(audio), videos_path, video_path(video),
      photographs_path, photograph_path(photo), narratives_path, narrative_path(narrative),
      forge_photograph_path(photo), forge_building_photograph_path(public_building, photo)
    ]

    sign_out editor
    paths.each do |path|
      get path
      expect(response).to have_http_status(:ok)
      page = response.parsed_body
      expect(page.at_css("a[href='#{building_path(public_building)}']")).to be_present
      expect(page.at_css("a[href='#{building_path(draft_building)}']")).to be_nil
      expect(page.text).not_to include(draft_building.address.address)
    end

    sign_in create(:builder)
    paths.each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.at_css("a[href='#{building_path(draft_building)}']")).to be_present
    end
  end

  it 'requires read access to a nested media route’s parent even when the media is public' do
    draft_building = create(:building)
    audio = Audio.create!(created_by: editor, buildings: [draft_building], reviewed_at: Time.current)
    photo = create_photograph(buildings: [draft_building], reviewed_at: Time.current)
    unrelated_audio = Audio.create!(created_by: editor, reviewed_at: Time.current)
    index_path = building_audios_path(draft_building)
    detail_path = building_audio_path(draft_building, audio)
    forge_path = forge_building_photograph_path(draft_building, photo)
    new_path = new_building_audio_path(draft_building)
    edit_path = edit_building_audio_path(draft_building, audio)

    sign_out editor
    content_editor = create(:active_user)
    content_editor.add_role(Role.find_by(name: 'content editor'))
    sign_in content_editor
    [index_path, detail_path, forge_path, new_path, edit_path].each do |path|
      get path
      expect(response).to redirect_to(root_path)
    end

    sign_in editor
    [detail_path, forge_path, new_path, edit_path].each do |path|
      get path
      expect(response).to have_http_status(:ok)
    end

    get index_path
    expect(index_row(audio)).to be_present
    expect(index_row(unrelated_audio)).to be_nil
    expect(response.parsed_body.at_css("form[action='#{index_path}'] input[name='q[full_text_search]']")).to be_present
  end

  it 'lets media editors replace readable buildings while preserving existing draft links' do
    linked = create(:building, :reviewed)
    replacement = create(:building, :reviewed)
    hidden = create(:building)
    other_hidden = create(:building)
    audio = Audio.create!(created_by: editor, buildings: [linked, hidden])
    content_editor = create(:active_user)
    content_editor.add_role(Role.find_by(name: 'content editor'))
    sign_in content_editor

    get edit_audio_path(audio)
    expect(response).to have_http_status(:ok)
    page = response.parsed_body
    expect(page.at_css("input[name='audio[building_ids][]'][value='#{linked.id}'][checked]")).to be_present
    expect(page.at_css("input[name='audio[building_ids][]'][value='#{hidden.id}']")).to be_nil
    expect(page.text).not_to include(hidden.address.address)

    patch audio_path(audio), params: { audio: { building_ids: ['', replacement.id.to_s] } }
    expect(response).to redirect_to(audio_path(audio))
    expect(audio.reload.buildings).to contain_exactly(replacement, hidden)

    patch audio_path(audio), params: { audio: { caption: 'Unchanged', building_ids: [other_hidden.id.to_s] } }
    expect(response).to redirect_to(root_path)
    expect(audio.reload.caption).to be_nil
    expect(audio.buildings).to contain_exactly(replacement, hidden)

    expect do
      post audios_path, params: { audio: { building_ids: [other_hidden.id.to_s] } }
    end.not_to change(Audio, :count)
    expect(response).to redirect_to(root_path)
  end

  it 'renders captions and dates as text in recording and photograph indexes' do
    caption = '<span data-media-caption>Warehouse</span>'
    date_text = '<span data-media-date>Late 1940s</span>'
    attributes = { caption:, date_text: }
    audio = Audio.create!(created_by: editor, **attributes)
    video = Video.create!(created_by: editor, **attributes)
    photo = create_photograph(**attributes)

    { audios_path => audio, videos_path => video, photographs_path => photo }.each do |path, record|
      get path
      row = index_row(record)
      expect(row.text).to include(caption, date_text)
      expect(row.css('[data-media-caption], [data-media-date]')).to be_empty
    end
  end

  it 'matches terms from captions, person variants, and only readable building names and addresses' do
    public_building = create(:building, :reviewed, name: 'Festival Depot',
                                                   addresses: [build(:address, name: 'Gooseberry')])
    draft_building = create(:building, created_by: editor, name: 'Copper Foundry',
                                       addresses: [build(:address, name: 'Winterberry')])
    person = create(:person, first_name: 'Dorothy', last_name: 'Miles')
    person.names.create!(first_name: 'Eliza', last_name: 'Ashford')
    attributes = { caption: 'Lantern interview', buildings: [public_building, draft_building], people: [person],
                   reviewed_at: Time.current }
    audio = Audio.create!(created_by: editor, **attributes)
    video = Video.create!(created_by: editor, **attributes)
    photo = create_photograph(**attributes)
    records = { audios_path => audio, videos_path => video, photographs_path => photo }

    sign_out editor
    records.each do |path, record|
      %w[festiv goose ashfo].each do |query|
        get path, params: { q: query }
        expect(index_row(record)).to be_present
      end
      get path, params: { q: { full_text_search: 'lanter goose' } }
      expect(index_row(record)).to be_present

      %w[copper winter].each do |query|
        get path, params: { q: query }
        expect(index_row(record)).to be_nil
      end
    end

    reader = create(:active_user)
    sign_in reader
    get audios_path, params: { q: { full_text_search: 'lanter winter' } }
    expect(index_row(audio)).to be_nil

    sign_out reader
    sign_in create(:builder)
    records.each do |path, record|
      get path, params: { q: { full_text_search: 'lanter winter' } }
      expect(index_row(record)).to be_present
      get path, params: { q: 'copper' }
      expect(index_row(record)).to be_present
    end
  end

  it 'keeps full-text matches within the nested media route’s association' do
    building = create(:building, :reviewed, addresses: [build(:address, name: 'Gooseberry')])
    linked = Audio.create!(created_by: editor, buildings: [building], caption: 'Lantern interview',
                           reviewed_at: Time.current)
    unrelated = Audio.create!(created_by: editor, caption: 'Gooseberry Lanterns', reviewed_at: Time.current)
    query = { q: { full_text_search: 'lanter goose' } }
    sign_out editor

    get audios_path, params: query
    expect(index_row(linked)).to be_present
    expect(index_row(unrelated)).to be_present

    get building_audios_path(building), params: query
    expect(index_row(linked)).to be_present
    expect(index_row(unrelated)).to be_nil
  end

  it 'requires every punctuation-normalized prefix and orders matches by relevance and ID' do
    attributes = { created_by: editor, reviewed_at: Time.current }
    distant = Audio.create!(**attributes, caption: 'Lantern from the winter festival archive at Gooseberry Hall')
    first = Audio.create!(**attributes, caption: 'Lantern Gooseberry')
    second = Audio.create!(**attributes, caption: 'Lantern Gooseberry')
    Audio.create!(**attributes, caption: 'Lantern festival')
    sign_out editor

    get audios_path, params: { q: { full_text_search: 'lanter: goose?' } }

    expect(response).to have_http_status(:ok)
    links = response.parsed_body.css('#photographs .list-group-item a').map { |link| link['href'] }
    expect(links.grep(%r{\A/audios/\d+\z})).to eq([audio_path(first), audio_path(second), audio_path(distant)])
  end

  it 'rejects a structured recording search with a non-text full-text filter' do
    [['Lantern'], { term: 'Lantern' }].each do |value|
      get audios_path, params: { q: { full_text_search: value } }

      expect(response).to have_http_status(:bad_request)
    end
  end

  it 'reviews a linked audio through its nested route and retains the first review on repeat' do
    building = create(:building, :reviewed)
    unrelated_building = create(:building, :reviewed)
    audio = Audio.create!(created_by: editor, buildings: [building])
    reviewer = create(:active_user)
    reviewer.add_role(Role.find_by(name: 'reviewer'))

    expect do
      put review_building_audio_path(unrelated_building, audio)
    end.to raise_error(ActiveRecord::RecordNotFound)
    expect(audio.reload).not_to be_reviewed

    sign_in reviewer
    path = review_building_audio_path(building, audio)
    put path
    expect(response).to redirect_to(audio_path(audio))
    expect(audio.reload.reviewed_by).to eq(reviewer)
    first_reviewed_at = audio.reviewed_at

    sign_in editor
    put path
    expect(response).to redirect_to(audio_path(audio))
    expect(audio.reload.reviewed_by).to eq(reviewer)
    expect(audio.reviewed_at).to eq(first_reviewed_at)
  end

  def create_photograph(**attributes)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(created_by: editor, **attributes,
                         file: { io: file, filename: 'favicon.png', content_type: 'image/png' })
    end
  end

  def index_row(record)
    expect(response).to have_http_status(:ok)
    response.parsed_body.css('#photographs .list-group-item').find do |row|
      row.at_css("a[href='#{polymorphic_path(record)}']")
    end
  end

  def detail
    expect(response).to have_http_status(:ok)
    response.parsed_body.at_css('#photograph-page > .row')
  end
end
