# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public Person census summary evidence', type: :request do
  include CensusPublicationSettings

  it 'uses the 1850 school indicator without treating an out-of-range 1900 month count as attendance' do
    set_census_publication(1850, public: true)
    set_census_publication(1900, public: true)
    person = create(:person, first_name: 'Ada', last_name: 'Jones', sex: 'F')
    locality = create(:locality)
    reviewed = { person:, locality:, reviewed_at: Time.current, first_name: 'Ada', last_name: 'Jones', sex: 'F' }
    earlier = create(:census1850_record, **reviewed, family_id: '1', page_number: 1, line_number: 1,
                                       age: 8, attended_school: true)
    later = create(:census1900_record, **reviewed, age: 58, attended_school: 999)

    get api_v1_person_path(person)

    expect(response).to have_http_status(:ok)
    payload = response.parsed_body
    expect(payload.fetch('summary')).to include('recorded as attending school in 1850.')
    expect(payload.fetch('census_observations').pluck('year', 'id')).to eq([[1850, earlier.id], [1900, later.id]])
    expect(payload.fetch('census_observations').first).not_to have_key('relation_to_head')

    later.update!(attended_school: 3)
    get api_v1_person_path(person)

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch('summary')).to include('recorded as attending school in both 1850 and 1900.')
  end

  it 'excludes a 1940 transient marker while citing a real 1950 household across sheets' do
    set_census_publication(1940, public: true)
    set_census_publication(1950, public: true)
    person = create(:person, first_name: 'Ada', last_name: 'Jones', sex: 'F')
    unrelated = create(:person, first_name: 'George', last_name: 'Brown', sex: 'M')
    spouse = create(:person, first_name: 'Henry', last_name: 'Jones', sex: 'M')
    locality = create(:locality)
    reviewed = { locality:, enum_dist: '52', reviewed_at: Time.current, page_side: 'A' }
    anchor = create(:census1940_record, **reviewed, person:, family_id: 'T', page_number: 12,
                                       first_name: 'Ada', last_name: 'Jones', sex: 'F', relation_to_head: 'Wife')
    transient = create(:census1940_record, **reviewed, person: unrelated, family_id: 'T', page_number: 12,
                                          first_name: 'George', last_name: 'Brown', sex: 'M', relation_to_head: 'Head')
    member = create(:census1950_record, **reviewed, person:, family_id: '119', page_number: 13, line_number: 1,
                                       first_name: 'Ada', last_name: 'Jones', sex: 'F', relation_to_head: 'Wife')
    head = create(:census1950_record, **reviewed, person: spouse, family_id: '119', page_number: 12, line_number: 30,
                                     first_name: 'Henry', last_name: 'Jones', sex: 'M', relation_to_head: 'Head')

    get api_v1_person_path(person)

    expect(response).to have_http_status(:ok)
    payload = response.parsed_body
    expect(payload.fetch('relationships').pluck('person_id')).to eq([spouse.id])
    expect(payload.fetch('summary')).to include('husband was Henry Jones')
    expect(payload.fetch('summary')).not_to include('George Brown')
    citations = payload.fetch('summary_source_links').pluck('year', 'record_id')
    expect(citations).to include([1950, member.id], [1950, head.id])
    expect(citations).not_to include([1940, transient.id])

    get polymorphic_path(anchor)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.text).not_to include('Other Family Members')
    expect(response.parsed_body.at_css("a[href='#{polymorphic_path(transient)}']")).to be_nil

    get polymorphic_path(member)
    expect(response).to have_http_status(:ok)
    family_card = response.parsed_body.css('.card').find { |card| card.at_css('.card-header')&.text == 'Other Family Members' }
    expect(family_card.at_css("a[href='#{polymorphic_path(head)}']")).to be_present
  end
end
