# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Malformed MIME headers', type: :request do
  ['/', '/api/v1/people', '/robots.txt', '/missing-page'].each do |path|
    it "rejects a malformed Accept header for #{path}" do
      get path, headers: { 'Accept' => 'invalid-mime-type' }

      expect(response).to have_http_status(:bad_request)
      expect(response.body).to be_empty
    end
  end

  it 'rejects a malformed Content-Type even when Accept is valid' do
    post '/run', params: '{}', headers: { 'Content-Type' => 'invalid-mime-type', 'Accept' => 'application/json' }

    expect(response).to have_http_status(:bad_request)
    expect(response.body).to be_empty
  end
end
