# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census records for a vocabulary term', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:vocabulary) { Vocabulary.by_name(:relation_to_head) }
  let(:term) { vocabulary.terms.find_or_create_by!(name: 'Head') }

  before { sign_in create(:administrator) }

  it 'returns an empty response for a census year without a vocabulary field' do
    get "#{vocabulary_term_path(vocabulary, term)}/peeps/1860/1"

    expect(response).to have_http_status(:no_content)
    expect(response.body).to be_empty
  end

  it 'loads only applicable census years from the term edit page' do
    get edit_vocabulary_term_path(vocabulary, term)

    expect(response).to have_http_status(:ok)
    years = Nokogiri::HTML(response.body).css('[data-controller="term-records"]').map { |element| element['data-year'] }
    expect(years).to eq(%w[1880 1900 1910 1920 1930 1940 1950])
  end

  it 'paginates matching records for an applicable census year' do
    locality = create(:locality)
    11.times do |index|
      create(:census1880_record, locality:, first_name: 'Beatrice', last_name: 'Brown',
                                 family_id: '1', page_number: 1, page_side: 'A', line_number: index + 1,
                                 relation_to_head: term.name, sex: 'F', race: 'W', enum_dist: '1')
    end

    get "#{vocabulary_term_path(vocabulary, term)}/peeps/1880/2"

    expect(response).to have_http_status(:ok)
    rows = Nokogiri::HTML.fragment(response.body).css('tbody tr')
    expect(rows.size).to eq(1)
    expect(rows.first.text).to include('Beatrice Brown')
  end
end
