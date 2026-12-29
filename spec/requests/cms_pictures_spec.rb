# frozen_string_literal: true

require 'rails_helper'
require 'vips'

RSpec.describe 'CMS picture variants', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:page) { Cms::Page.create!(title: 'Gallery', url_path: '/gallery', published: true) }
  let(:picture) { page.widgets.create!(type: 'Cms::Picture', name: 'photo', human_name: 'Photo') }
  let(:path) { picture_path(picture, 'half', 'phone') }

  around do |example|
    previous = ENV['BASE_URL']
    ENV['BASE_URL'] = 'www.example.com'
    example.run
  ensure
    ENV['BASE_URL'] = previous
  end

  before do
    bytes = Vips::Image.black(800, 400).pngsave_buffer
    picture.file.attach(io: StringIO.new(bytes), filename: 'photo.png')
  end

  after { picture.file.purge }

  def expect_hidden
    get path
    expect(response).to have_http_status(:not_found)
    expect(response.headers['Location']).to be_nil
    expect(response.body).to be_empty
  end

  def expect_variant
    get path
    expect(response).to have_http_status(:found)
    expect(URI(response.location).path).to start_with('/rails/active_storage/representations/')
    expect(response.headers['Cache-Control']).to include('no-store')
  end

  it 'hides an unpublished picture from guests and ordinary members but permits editor preview' do
    page.update!(published: false)
    expect_hidden
    sign_in create(:active_user)
    expect_hidden
    sign_in create(:administrator)
    expect_variant
  end

  it 'serves a published picture anonymously and checks visibility again after unpublishing' do
    expect_variant
    follow_redirect!
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(Vips::Image.new_from_buffer(response.body, '').width).to eq(740)
    page.update!(published: false)
    expect_hidden
  end

  it 'respects both page and widget membership requirements' do
    page.update!(access_callback: 'user_signed_in?')
    expect_hidden
    page.update!(access_callback: nil)
    picture.update!(access_callback: 'user_signed_in?')
    expect_hidden
    sign_in create(:active_user)
    expect_variant
  end

  it 'does not expose a widget with an unknown access rule' do
    picture.update!(access_callback: 'missing_access_rule?')
    expect_hidden
    page.update!(template: '{{photo}}')
    get page.url_path
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('.cms-image')).to be_nil
  end

  it 'requires edit permission for direct previews of application templates' do
    page.update!(controller: 'HomeController', action: 'index')
    expect_hidden
    sign_in create(:administrator)
    expect_variant
  end
end
