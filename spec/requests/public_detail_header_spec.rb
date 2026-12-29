# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public detail navigation', type: :request do
  include CensusPublicationSettings
  include Devise::Test::IntegrationHelpers

  let(:locality) { create(:locality) }
  let(:person) { create(:person) }
  let(:building) { create(:building, :reviewed, locality:) }
  let(:record) { create(:census1910_record, locality:, reviewed_at: Time.current) }

  def header(path, **params)
    get(path, params:)
    expect(response).to have_http_status(:ok)
    response.parsed_body.css('#main-header').to_a.sole
  end

  it 'renders one shared header for three distinct public documents' do
    create(:locality)
    set_census_publication(1910, public: true)
    Setting.find_by!(key: 'document_page_title').update!(value: 'Shared navigation test')
    paths = [person_path(person), building_path(building), polymorphic_path(record)]
    renders = []
    listener = lambda do |event|
      renders << event if event.payload[:identifier].end_with?('/layouts/_header.html.slim')
    end

    headers = ActiveSupport::Notifications.subscribed(listener, 'render_partial.action_view') do
      paths.map { |path| header(path) }
    end

    expect(headers.map(&:to_html).uniq.size).to eq(1)
    expect(headers.first.text).to include('Shared navigation test', '1910 US Census')
    expect(headers.first.at_css('turbo-frame#header-locality-picker')['loading']).to eq('lazy')
    expect(renders.size).to eq(1)
  end

  it 'updates the public menu when the picker, published years or document title change' do
    set_census_publication(1910, public: true)
    first = header(person_path(person))
    expect(first.text).to include('1910 US Census')
    expect(first.at_css('[data-locality-picker]')).to be_nil

    create_list(:locality, 2)
    expect(header(person_path(create(:person))).at_css('#header-locality-picker')).to be_present
    set_census_publication(1910, public: false)
    expect(header(person_path(create(:person))).text).not_to include('1910 US Census')
    Setting.find_by!(key: 'document_page_title').update!(value: 'Archive & Sources')
    expect(header(person_path(create(:person))).text).to include('Archive & Sources')
  end

  it 'uses the current mount path for navigation links' do
    expect(header(person_path(person)).at_css('#login-menu-item a')['href']).to eq(new_user_session_path)
    login_path = new_user_session_path
    get person_path(create(:person)), env: { 'SCRIPT_NAME' => '/archive' }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('#login-menu-item a')['href']).to eq("/archive#{login_path}")
  end

  it 'keeps locality-specific and signed-in controls out of the shared header' do
    create(:locality)
    path = building_path(building)
    public_menu = header(path)
    expect(public_menu.at_css('#login-menu-item')).to be_present
    selected = header(path, locality_slug: locality.slug)
    expect(selected.at_css('[data-locality-picker-label]').text.strip).to eq(locality.short_name)
    expect(selected.at_css('[data-locality-picker] form')).to be_present

    admin = create(:administrator)
    sign_in admin
    private_menu = header(path)
    expect(private_menu.at_css('#admin-menu-item')).to be_present
    expect(private_menu.at_css('#user-name').text).to eq(admin.name)
    expect(private_menu.at_css('#login-menu-item')).to be_nil
    sign_out admin
    expect(header(person_path(person)).to_html).to eq(public_menu.to_html)
  end
end
