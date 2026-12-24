# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Media display', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:editor) { create(:administrator) }

  before { sign_in editor }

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
