# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public search result layout', type: :request do
  include Devise::Test::IntegrationHelpers

  it 'keeps the type with the title and renders readable, escaped text without a photo' do
    create(:person, first_name: 'Frank', last_name: 'Spencer', birth_year: 1891, is_birth_year_estimated: true,
                    pob: 'New York', is_pob_estimated: true,
                    description: '<p>At the "parades" it was Frank&#39;s &lt;band&gt;.</p>')

    get global_search_path(q: 'parades')
    hit = response.parsed_body.css('.public-hit').sole
    expect(hit.at_css('.public-hit-type + h2 a').text).to eq('Frank Spencer')
    expect(hit.text).to include('Born about 1891 in New York', %q{At the "parades" it was Frank's <band>.})
    expect(hit.text).not_to include('estimated birthplace')
    expect(hit.css('img, band, script')).to be_empty
  end

  it 'shows only the first public gallery image and the photograph itself, even for administrators' do
    sign_in create(:administrator)
    person = create(:person, last_name: 'March')
    other = create(:person, last_name: 'March')
    building = create(:building, :reviewed, name: 'March Hall')
    photo('Private', [person, other], [building], reviewed_at: nil)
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
  end

  def photo(caption, people, buildings, reviewed_at: Time.current, **attributes)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(caption:, people:, buildings:, reviewed_at:, created_by: create(:user),
                         file: { io: file, filename: 'favicon.png', content_type: 'image/png' }, **attributes)
    end
  end
end
