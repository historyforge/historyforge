# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Global search access', type: :request do
  include_context 'Human check provider'

  it 'rejects recognized bots on both the instructions and results routes' do
    [global_search_path, global_search_path(q: 'Smith')].each do |path|
      get path, headers: { 'User-Agent' => 'Googlebot/2.1' }
      expect(response).to have_http_status(:not_found)
      expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
      expect(response.headers['Cache-Control']).to include('no-store')
    end
  end

  it 'resumes a direct deep link after verification and reuses the pass for instructions' do
    path = global_search_path(q: 'Hawthorn', filter: 'person', page: 8417)
    get path
    expect_human_handoff(path)
    post human_check_path, params: { return_to: path, human_check_token: human_token }
    expect(response).to redirect_to(path)
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('No more results')
    get global_search_path
    expect(response.parsed_body.at_css('.public-results h1').text).to eq('How to search')
  end

  it 'verifies the instructions and each search mode' do
    [{}, { q: 'Smith' }, { q: 'Smi', partial: 'names' }, { q: 'Smith', page: 2 },
     { q: 'people born before 1890', filter: 'person', interpret: 'filters' }].each do |query|
      path = global_search_path(**query)
      get path
      expect_human_handoff(path)
    end
  end
end

RSpec.describe 'Search review badges', type: :request do
  include CensusPublicationSettings
  include Devise::Test::IntegrationHelpers
  include_context 'Human check provider'

  it 'labels only unreviewed destinations, including a building matched through its address' do
    set_census_publication(1920, public: true)
    user = create(:administrator)
    sign_in user
    building = create(:building, name: 'Library')
    building.addresses.create!(name: 'Quarry')
    create(:building, :reviewed, name: 'Quarry Hall')
    create(:person, last_name: 'Quarry')
    row = create(:census1920_record, last_name: 'Quarry')
    photo = Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(caption: 'Quarry', created_by: user,
                         file: { io: file, filename: 'quarry.png', content_type: 'image/png' })
    end

    get global_search_path(q: 'Quarry')
    expect(response.headers['Cache-Control']).to include('no-store')
    expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    hits = response.parsed_body.css('.public-hit')
    expect(hits.size).to eq(5)
    marked = hits.filter_map do |hit|
      hit.at_css('h2 a')['href'] if hit.at_css('.public-hit-type .badge')&.text == 'Unreviewed'
    end
    expect(marked).to contain_exactly(building_path(building), photograph_path(photo),
                                      census_record_path(**row.census_definition.route_options, id: row.id))
  end
end
