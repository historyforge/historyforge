# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public search result layout', type: :request do
  include_context 'Verified visitor'
  include Devise::Test::IntegrationHelpers

  it 'highlights whole search words and their inflections only in the excerpt' do
    create(:person, last_name: 'March', pob: 'March',
                    description: 'March bands played at parades. A PARADE of bands passed the bandstand. &lt;em&gt;')
    get global_search_path(q: 'march parade band')
    hit = response.parsed_body.css('.public-hit').sole
    expect(hit.css('mark').map(&:text)).to eq(%w[March bands parades PARADE bands])
    expect(hit.css('h2 mark, .mb-1 mark, em')).to be_empty
    expect(hit.at_css('.text-secondary').text).to end_with('bandstand. <em>')
  end

  it 'centers a photograph excerpt on a stemmed match beyond the opening words' do
    photo = photo('Skate', [], [], description: "#{'Winter sports. ' * 40}Skating on the lake.")
    get global_search_path(q: 'skate')
    hit = response.parsed_body.css('.public-hit').sole
    expect(hit.at_css('h2 a')['href']).to eq(photograph_path(photo))
    expect(hit.css('mark').sole.text).to eq('Skating')
    expect(hit.at_css('.text-secondary').text).to end_with('Skating on the lake.')
  end

  it 'keeps complete words and numbers at both edges of a match' do
    before = ['neighborhood'] * 20
    after = ['12,345,678'] * 20
    create(:person, description: [*before, 'parades', *after].join(' '))

    get global_search_path(q: 'parades')
    passage = response.parsed_body.css('.public-hit .text-secondary').sole.text
    expect(passage).to match(/\A…(?:neighborhood )+parades(?: 12,345,678)+…\z/)
  end

  it 'ends the opening passage on a whole word when only the name matches' do
    create(:person, last_name: 'Spencer', description: 'neighborhood ' * 40)

    get global_search_path(q: 'Spencer')
    passage = response.parsed_body.css('.public-hit .text-secondary').sole.text
    expect(passage).to match(/\Aneighborhood(?: neighborhood)+…\z/)
  end

  it 'keeps the type with the title and renders readable, escaped text without a photo' do
    create(:person, first_name: 'Frank', last_name: 'Spencer', birth_year: 1891, is_birth_year_estimated: true,
                    pob: 'New York', is_pob_estimated: true,
                    description: '<p>At the "parades" it was Frank&#39;s &lt;band&gt;.</p>')

    get global_search_path(q: 'parades')
    hit = response.parsed_body.css('.public-hit').sole
    expect(hit.at_css('.public-hit-heading h2 a').text).to eq('Frank Spencer')
    expect(hit.at_css('h2 + .public-hit-type').text.strip).to eq('Person')
    expect(hit.text).to include('Born about 1891 in New York', %q{At the "parades" it was Frank's <band>.})
    expect(hit.text).not_to include('estimated birthplace')
    expect(hit.css('img, band, script')).to be_empty
  end

  it 'uses the first readable gallery image and the photograph itself' do
    person = create(:person, last_name: 'March')
    other = create(:person, last_name: 'March')
    building = create(:building, :reviewed, name: 'March Hall')
    draft = photo('Private', [person, other], [building], reviewed_at: nil)
    photo('Later', [person], [building], date_year: '1950')
    first = photo('March celebration', [person], [building], date_year: '1910')

    get global_search_path(q: 'March')
    hits = response.parsed_body.css('.public-hit').index_by { |hit| hit.at_css('h2 a')['href'] }
    expect(hits.fetch(person_path(other)).css('img')).to be_empty
    [person, building, first].each do |record|
      image = hits.fetch(polymorphic_path(record)).css('img').sole
      expect(image['src']).to include(first.file.blob.signed_id)
      expect(image['loading']).to eq('lazy')
    end

    sign_in create(:administrator)
    get global_search_path(q: 'March')
    hit = response.parsed_body.css('.public-hit').find { |item| item.at_css('h2 a')['href'] == person_path(other) }
    expect(hit.css('img').sole['src']).to include(draft.file.blob.signed_id)
  end

  def photo(caption, people, buildings, reviewed_at: Time.current, **attributes)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(caption:, people:, buildings:, reviewed_at:, created_by: create(:user),
                         file: { io: file, filename: 'favicon.png', content_type: 'image/png' }, **attributes)
    end
  end
end
