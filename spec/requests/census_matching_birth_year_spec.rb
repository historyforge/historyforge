# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census match suggestions with recorded age evidence', type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings

  let(:name) { { first_name: 'Edna', last_name: 'Sunderland', sex: 'F' } }

  before do
    reviewer = create(:active_user)
    reviewer.add_role(Role.find_by(name: 'reviewer'))
    sign_in reviewer
    set_census_publication(1900, public: true)
    set_census_publication(1910, public: true)
  end

  it 'uses the separately recorded 1900 birth year when the age is unknown' do
    create(:census1910_record)
    source = create(:census1900_record, **name, age: 999, birth_year: 1875)
    plausible = create(:person, **name, birth_year: 1876, is_birth_year_estimated: false)
    far_outside = create(:person, **name, birth_year: 1840, is_birth_year_estimated: false)

    get polymorphic_path(source)

    expect(response).to have_http_status(:ok)
    expect(suggestion_links).to include(person_path(plausible))
    expect(suggestion_links).not_to include(person_path(far_outside))
  end

  it 'does not exclude plausible people based on a recorded age older than 120' do
    create(:census1900_record)
    source = create(:census1910_record, **name, age: 121)
    candidates = [1875, 1885].map do |birth_year|
      create(:person, **name, birth_year:, is_birth_year_estimated: false)
    end

    get polymorphic_path(source)

    expect(response).to have_http_status(:ok)
    expect(suggestion_links).to match_array(candidates.map { |person| person_path(person) })
  end

  def suggestion_links
    response.parsed_body.css('section[aria-label="Person match suggestions"] .match-suggestion-person a')
            .map { |link| link['href'] }
  end
end
