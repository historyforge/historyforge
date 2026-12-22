# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census search filter metadata', type: :request do
  include Devise::Test::IntegrationHelpers

  it 'uses the schedule from the URL for both canonical and legacy clients' do
    parameters = { year: 1940, format: :json }

    get advanced_search_filters_census_records_path(**parameters)
    expect(response).to have_http_status(:ok)
    filters = response.parsed_body.fetch('filters')
    expect(filters).to include('last_name', 'wages_or_salary_amount')

    get advanced_search_filters_legacy_census_records_path(**parameters)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch('filters')).to eq(filters)
  end

  it 'applies the schedule visibility settings to filter metadata' do
    allow(Setting).to receive(:can_view_public?).and_call_original
    allow(Setting).to receive(:can_view_public?).with(1940).and_return(false)
    allow(Setting).to receive(:can_view_private?).with(1940).and_return(true)
    path = advanced_search_filters_census_records_path(year: 1940, format: :json)

    get path
    expect(response).to redirect_to(root_path)

    sign_in create(:active_user)
    get path
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch('filters')).to have_key('wages_or_salary_amount')
  end
end
