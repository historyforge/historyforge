# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census search filter metadata', type: :request do
  include CensusPublicationSettings
  include Devise::Test::IntegrationHelpers
  include_context 'Verified visitor'

  it 'uses the schedule from the URL for both canonical and legacy clients' do
    set_census_publication(1940, public: true, private: false)
    get census_search_path(year: 1940)
    expect(response).to have_http_status(:ok)
    path = response.parsed_body.at_css('#grid')['data-filters-url']
    expect(path).to eq(advanced_search_filters_census_records_path(year: 1940, format: :json))

    get path
    expect(response).to have_http_status(:ok)
    filters = response.parsed_body.fetch('filters')
    expect(filters).to include('last_name', 'wages_or_salary_amount')

    get advanced_search_filters_legacy_census_records_path(year: 1940, format: :json)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch('filters')).to eq(filters)
  end

  it 'applies the schedule visibility settings to filter metadata', :unverified do
    set_census_publication(1940, public: false, private: true)
    path = advanced_search_filters_census_records_path(year: 1940, format: :json)

    get path
    expect(response).to redirect_to(root_path)

    sign_in create(:active_user)
    get census_search_path(year: 1940)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('#grid')['data-filters-url']).to eq(path)
    get path
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch('filters')).to have_key('wages_or_salary_amount')

    set_census_publication(1940, private: false)
    get census_search_path(year: 1940)
    expect(response).to redirect_to(root_path)
    get path
    expect(response).to redirect_to(root_path)
  end
end
