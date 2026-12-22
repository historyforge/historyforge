# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Media display', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:editor) { create(:administrator) }

  before { sign_in editor }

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
    get building_photograph_path(building, dated, forge_view: '1')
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
