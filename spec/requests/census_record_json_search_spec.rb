# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census record JSON search', type: :request do
  include_context 'Verified visitor'

  it 'rejects malformed filters before saving them as the last search' do
    { 1900 => 'A', 1950 => '74' }.each do |year, value|
      get "/census/#{year}?s=#{value}", headers: { 'User-Agent' => 'Mozilla 5.0 (ExaSearchBot/1.0)' }
      expect(response).to have_http_status(:moved_permanently)
      follow_redirect!
      expect(response).to have_http_status(:bad_request)
      get "/census/us/#{year}"
      expect(response).to have_http_status(:ok)
    end
    get grid_census_records_path(year: 1900, format: :json), params: { s: '["A"]' }
    expect(response).to have_http_status(:bad_request)
  end

  it 'returns rows for matching reviewed records when grid pagination is omitted' do
    match = create(:census1940_record, last_name: 'Hasbrouck', reviewed_at: Time.current)
    create(:census1940_record, last_name: 'Hasbrouck')
    create(:census1940_record, last_name: 'Brown', reviewed_at: Time.current)

    get grid_census_records_path(year: 1940, format: :json), params: { s: { last_name_cont: 'Hasbrouck' } }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.sole.fetch('name')).to include(
      'id' => match.id, 'name' => CensusRecords::DisplayFields.new(match).name
    )
  end

  it 'matches census text filters regardless of capitalization' do
    attributes = { locality: create(:locality), page_number: 1, page_side: 'A', enum_dist: '1',
                   family_id: '1', relation_to_head: 'Head', reviewed_at: Time.current }
    match = create(:census1950_record, first_name: 'Rowland', middle_name: 'L', last_name: 'Teeter',
                                      occupation: 'Commercial Artist', notes: 'Worked 50% of the year',
                                      line_number: 1, **attributes)
    create(:census1950_record, first_name: 'Ray', last_name: 'Teeters', occupation: 'Advertising',
                              notes: 'Worked 500 hours', line_number: 2, **attributes)

    [
      { last_name_eq: 'teeter' },
      { first_name_eq: 'ROWLAND', middle_name_eq: 'l', last_name_start: 'tEe' },
      { occupation_end: 'aRTIST' },
      { occupation_not_cont: 'ADVERTISING' },
      { occupation_has_any_term: '"commercial artist" carpenter' },
      { notes_cont: 'WORKED 50%' }
    ].each do |filters|
      get grid_census_records_path(year: 1950, format: :json), params: { s: filters, from: 0, to: 100 }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.map { |row| row.dig('name', 'id') }).to eq([match.id])
    end
  end
end
