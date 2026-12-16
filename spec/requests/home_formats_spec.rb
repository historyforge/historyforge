# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Home page response formats', type: :request do
  it 'renders the home page as HTML' do
    get root_path

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
    expect(response.body).to include('Welcome to HistoryForge')
  end

  it 'returns 406 when a crawler requests an unsupported format' do
    get root_path, headers: { 'Accept' => 'application/json', 'User-Agent' => 'Andi-SearchBot 1.0' }

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end
end
