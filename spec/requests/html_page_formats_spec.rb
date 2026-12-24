# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'HTML page response formats', type: :request do
  include Devise::Test::IntegrationHelpers

  %w[/stats /searches/saved/people /forge /kiosk /contact /volunteer_applications/new /flags /documents].each do |path|
    it "returns 406 for #{path}?format=json" do
      get path, params: { format: 'json' }

      expect(response).to have_http_status(:not_acceptable)
      expect(response.body).to be_empty
    end
  end

  it 'still serves JSON on the home controller autocomplete action' do
    get search_people_path, params: { term: 'Atwater', format: 'json' }

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('application/json')
  end

  it 'preserves the permission redirect for anonymous visitors' do
    get settings_path(format: :json)

    expect(response).to redirect_to(root_path)
  end

  it 'rejects a JSON-only Accept header on a readable narrative' do
    narrative = create(:narrative, created_by: create(:active_user), reviewed_at: Time.current,
                                   story: 'Mill history', sources: 'Newspaper')
    get narrative_path(narrative), headers: { 'Accept' => 'application/json' }

    expect(response).to have_http_status(:not_acceptable)
  end

  it 'rejects JSON on an authorized administration page' do
    sign_in create(:administrator)
    get settings_path(format: :json)

    expect(response).to have_http_status(:not_acceptable)
  end

  it 'rejects JSON for a published CMS page with an explicit layout' do
    page = Cms::Page.create!(title: 'Archives', url_path: '/archives', published: true)
    get cms_page_path(page), params: { format: 'json' }

    expect(response).to have_http_status(:not_acceptable)
  end

  it 'rejects JSON for the locality picker' do
    get picker_localities_path, params: { return_to: '/', format: 'json' }

    expect(response).to have_http_status(:not_acceptable)
  end

  it 'rejects JavaScript-only requests instead of serving the HTML picker' do
    get picker_localities_path, params: { return_to: '/' }, headers: { 'Accept' => 'text/javascript' }

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'rejects JSON when validation would redisplay an HTML form' do
    sign_in create(:administrator)
    post narratives_path, params: { format: 'json', narrative: { story: 'Draft', sources: '' } }

    expect(response).to have_http_status(:not_acceptable)
  end
end
