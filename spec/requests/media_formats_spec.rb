# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Media index response formats', type: :request do
  %i[narratives photographs audios videos].each do |collection|
    it "returns 406 for a paginated #{collection} request with format=json" do
      get public_send("#{collection}_path"), params: { page: 251, format: 'json' }

      expect(response).to have_http_status(:not_acceptable)
      expect(response.body).to be_empty
    end
  end

  it 'serves HTML when the client accepts any format' do
    get narratives_path, headers: { 'Accept' => '*/*' }

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
  end
end
