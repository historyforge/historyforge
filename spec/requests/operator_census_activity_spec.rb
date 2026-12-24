# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Operator census activity', type: :request do
  include CensusPublicationSettings

  let(:operator) { create(:census_taker) }
  let(:reviewer) do
    create(:active_user).tap { |user| user.add_role Role.find_by(name: 'reviewer') }
  end

  def sign_in_as(user)
    post user_session_path, params: { user: { email: user.email, password: 'b1g_sekrit' } }
  end

  it 'shows an operator picker before an operator has been selected' do
    sign_in_as(reviewer)

    get operator_census_activity_path

    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    picker = page.at_css("form[action='#{operator_census_activity_path}']")
    expect(picker.at_css('input[name="creator_id"]')['value']).to be_blank
    expect(picker.at_css('input[type="search"]')['data-autocomplete-url']).to eq(creator_autocomplete_users_path(format: :json))
    expect(page.at_css('table')).to be_nil
  end

  it 'links to recent operators in order of their latest visible record in the current locality' do
    set_census_publication(1910, public: true, private: false)
    set_census_publication(1930, public: false, private: true)
    set_census_publication(1940, public: false, private: false)
    locality = create(:locality)
    other_locality = create(:locality)
    other_operator = create(:census_taker)
    hidden_operator = create(:census_taker)
    create(:census1930_record, locality:, created_by: operator, created_at: 2.days.ago)
    create(:census1910_record, locality:, created_by: operator, created_at: 4.days.ago)
    create(:census1930_record, locality:, created_by: reviewer, created_at: 3.days.ago, updated_at: 1.hour.ago)
    create(:census1910_record, locality: other_locality, created_by: other_operator, created_at: 1.day.ago)
    create(:census1940_record, locality:, created_by: hidden_operator, created_at: 1.day.ago)
    sign_in_as(reviewer)

    get operator_census_activity_path, params: { locality_slug: locality.slug }

    expect(response).to have_http_status(:ok)
    links = Nokogiri::HTML(response.body).css('#recent-operators a')
    urls = links.map { |link| URI.parse(link['href']) }
    expect(urls.map(&:path)).to eq([operator_census_activity_path, operator_census_activity_path])
    expect(urls.map { |url| Rack::Utils.parse_nested_query(url.query)['creator_id'] })
      .to eq([operator.id.to_s, reviewer.id.to_s])

    get links.first['href']

    expect(response).to have_http_status(:ok)
    rows = Nokogiri::HTML(response.body).css('table tbody tr')
    expect(rows.map { |row| [row.at_css('th').text, row.at_css('td').text] })
      .to eq([['1910 US Census', '1'], ['1930 US Census', '1']])
  end

  it 'counts records for the selected operator in the current locality and links to matching census grids' do
    set_census_publication(1910, public: true, private: false)
    set_census_publication(1930, public: false, private: true)
    set_census_publication(1940, public: false, private: false)
    locality = create(:locality)
    sign_in_as(operator)
    post census1910_records_path, params: {
      census_record: {
        first_name: 'Clara', last_name: 'Bell', county: 'Tompkins', page_number: 3, page_side: 'A',
        line_number: 4, enum_dist: 12, locality_id: locality.id, family_id: 15, dwelling_number: 8,
        relation_to_head: 'Head', language_spoken: 'English'
      }
    }
    expect(response).to have_http_status(:redirect)
    draft = Census1910Record.find_by!(first_name: 'Clara', last_name: 'Bell', locality:)
    expect(draft).to have_attributes(created_by: operator, reviewed_at: nil)
    delete destroy_user_session_path

    reviewed = create(:census1910_record, locality:, created_by: operator,
                                           reviewed_by: reviewer, reviewed_at: Time.current)
    census_1930 = create_list(:census1930_record, 2, locality:, created_by: operator)
    create(:census1910_record, locality:, created_by: reviewer)
    create(:census1910_record, locality: create(:locality), created_by: operator)
    create(:census1940_record, locality:, created_by: operator)
    sign_in_as(reviewer)

    get operator_census_activity_path, params: { creator_id: operator.id, locality_slug: locality.slug }

    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('input[name="creator_id"]')['value']).to eq(operator.id.to_s)
    rows = page.css('table tbody tr')
    expect(rows.map { |row| [row.at_css('th').text, row.at_css('td').text] })
      .to eq([['1910 US Census', '2'], ['1930 US Census', '2']])

    { 1910 => [draft, reviewed], 1930 => census_1930 }.each do |year, records|
      link = rows.css('th a').find { |anchor| anchor.text == "#{year} US Census" }
      url = URI.parse(link['href'])
      expect(url.path).to eq(census_search_path(year:))
      expect(Rack::Utils.parse_nested_query(url.query).dig('s', 'creator_id')).to eq(operator.id.to_s)

      get link['href']
      get response.parsed_body.at_css('#grid')['data-results-url']

      expect(response).to have_http_status(:ok)
      links = response.parsed_body.pluck('name')
      expect(links.pluck('id')).to match_array(records.map(&:id))

      links.each do |record_link|
        get record_link.fetch('href')
        expect(response).to have_http_status(:ok)
      end
    end
  end

  it 'denies guests and census takers access to operator activity' do
    get operator_census_activity_path, params: { creator_id: operator.id }
    expect(response).to redirect_to(root_path)

    sign_in_as(operator)
    get operator_census_activity_path, params: { creator_id: operator.id }
    expect(response).to redirect_to(root_path)
  end

  it 'returns 404 for an unknown operator' do
    sign_in_as(reviewer)

    get operator_census_activity_path, params: { creator_id: reviewer.id + 1 }

    expect(response).to have_http_status(:not_found)
  end
end
