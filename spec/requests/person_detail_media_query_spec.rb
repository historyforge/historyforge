# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Person detail media queries', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:person) { create(:person) }

  def fetch_page(path)
    queries = []
    capture = lambda do |event|
      sql = event.payload[:sql]
      queries << sql if sql.match?(/\b(?:FROM|JOIN) "?(?:people|people_photographs|audios_people|people_videos|narratives_people|photographs|audios|videos|narratives)"?\b/i)
    end
    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') { get path }
    expect(response).to have_http_status(:ok)
    queries
  end

  it 'checks the four link tables in the Person lookup and skips empty collections' do
    queries = fetch_page(person_path(person))
    expect(queries.size).to eq(1)
    expect(queries.first).to include('people_photographs', 'audios_people', 'people_videos', 'narratives_people')
    expect(response.parsed_body.css('.person-associated-content').text.strip).to be_empty
  end

  it 'loads only the linked collection on both pages and respects review status and date order' do
    author = create(:active_user)
    attributes = { created_by: author, people: [person], date_type: :year }
    later = Audio.create!(**attributes, date_year: '1930', reviewed_at: Time.current)
    earlier = Audio.create!(**attributes, date_year: '1910', reviewed_at: Time.current)
    draft = Audio.create!(**attributes, date_year: '1920')

    [person_path(person), forge_person_path(person)].each do |path|
      queries = fetch_page(path)
      expect(queries.size).to eq(2)
      expect(response.parsed_body.css('.person-associated-content [id^="audio_"]').map { |node| node['id'] })
        .to eq([earlier, later].map { |audio| "audio_#{audio.id}" })
    end

    sign_in create(:administrator)
    get person_path(person)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.css('.person-associated-content [id^="audio_"]').map { |node| node['id'] })
      .to eq([earlier, draft, later].map { |audio| "audio_#{audio.id}" })
  end
end
