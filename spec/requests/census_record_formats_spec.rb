# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census record response formats', type: :request do
  let(:record) do
    create(:census1880_record, locality: create(:locality), first_name: 'Beatrice', last_name: 'Brown',
                              family_id: '1', page_number: 1, page_side: 'A', line_number: 1,
                              relation_to_head: 'Head', sex: 'F', race: 'W', enum_dist: '1',
                              reviewed_at: Time.current)
  end

  it 'returns 406 for a filtered index URL with a Markdown extension' do
    get census_records_path(year: 1950, format: :md),
        params: { s: { enum_dist_eq: '47', page_number_eq: '3' }, year: 1950 },
        headers: { 'User-Agent' => 'Andi-SearchBot 1.0' }

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'serves the HTML detail page' do
    get census_record_path(year: 1880, id: record.id)

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
  end

  it 'returns an empty 406 for a detail URL with a JSON extension, even when HTML is accepted' do
    get census_record_path(year: 1880, id: record.id, format: :json), headers: { 'Accept' => 'text/html' }

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'returns an empty 406 for non-HTML Accept headers regardless of record availability' do
    %w[application/json application/xml].each do |format|
      get census_record_path(year: 1880, id: record.id + 1_000_000), headers: { 'Accept' => format }

      expect(response).to have_http_status(:not_acceptable)
      expect(response.body).to be_empty
    end
  end

  it 'serves HTML when the client accepts JSON and HTML' do
    get census_record_path(year: 1880, id: record.id),
        headers: { 'Accept' => 'application/json, text/html;q=0.8' }

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
    expect(Nokogiri::HTML(response.body).at_css('h1').text).to eq('Brown, Beatrice')
  end

  it 'does not expose unreviewed records to anonymous callers' do
    record.update!(reviewed_at: nil)

    get census_record_path(year: 1880, id: record.id),
        headers: { 'Accept' => 'application/json, text/html;q=0.8' }

    expect(response).to redirect_to(root_path)
  end

  it 'serves records from years without a relationship column' do
    older_record = create(:census1850_record, locality: record.locality, reviewed_at: Time.current,
                                            first_name: 'Abigail', last_name: 'Brown', family_id: '1',
                                            page_number: 1, line_number: 1)

    get census_record_path(year: 1850, id: older_record.id)

    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css('h1').text).to eq('Brown, Abigail')
  end
end
