# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Media contribution forms', type: :request do
  let(:crawler) { { 'User-Agent' => 'Mozilla/5.0 (compatible; ExaSearchBot/1.0; +https://crawler.exa.ai/)' } }

  it 'stops anonymous crawlers before saving or redirecting standalone and nested forms' do
    parents = [nil, create(:person), create(:building, :reviewed)]
    parents.product([Photograph, Video, Audio, Narrative]).each do |parent, model|
      get new_polymorphic_path([parent, model].compact), headers: crawler

      expect(response).to have_http_status(:not_found)
      expect(response.body).to be_empty
      expect(response.headers['Location']).to be_nil
      expect(response.headers['Cache-Control']).to include('no-store')
      expect(session[:user_return_to]).to be_nil
      expect(flash[:error]).to be_nil
    end
  end

  it 'leaves the public media listing and reviewed media readable to crawlers' do
    audio = Audio.create!(created_by: create(:active_user), reviewed_at: Time.current)
    get audios_path, headers: crawler
    expect(response).to have_http_status(:ok)
    get audio_path(audio), headers: crawler
    expect(response).to have_http_status(:ok)
  end

  it 'returns a visitor to the requested form after signing in' do
    user = create(:active_user)
    path = new_person_narrative_path(create(:person))
    get path
    expect(response).to redirect_to(new_user_session_path)
    expect(flash[:error]).to include('Please sign in')

    post user_session_path, params: { user: { email: user.email, password: 'b1g_sekrit' } }
    expect(response).to redirect_to(path)
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('form#new_narrative')).to be_present
  end
end
