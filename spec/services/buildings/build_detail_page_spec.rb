# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Buildings::BuildDetailPage do
  include CensusPublicationSettings

  it 'loads only display fields for the page and preserves full records for other consumers' do
    set_census_publication(1850, public: true)
    set_census_publication(1910, public: true)
    building = create(:building, :reviewed)
    common = { building:, locality: building.locality, reviewed_at: Time.current }
    earlier = create(:census1850_record, **common, first_name: 'Martha', last_name: 'Hart', sex: 'F',
                                         family_id: '1', page_number: 1, line_number: 1)
    later = create(:census1910_record, **common, occupation: 'Teacher', relation_to_head: 'Head',
                                       street_house_number: '42', street_name: 'Oak', apartment_number: '2')

    page = described_class.call(building:, user: nil, ability: Ability.new(nil), map_locality_id: nil,
                                url_options: { host: 'example.test' })
    rows = page.census_households.values.flatten
    expect(rows).to eq([earlier, later])
    expect(rows.first.name).to eq('Martha Hart')
    expect(rows.last).to have_attributes(occupation: 'Teacher', relation_to_head: 'Head', street_address: '42 Oak Apt. 2')
    expect(rows.flat_map(&:attribute_names)).not_to include('created_at', 'updated_at', 'notes', 'data')
    expect(rows).to all(be_readonly)

    full = Buildings::FindResidents.call(building:, year: 1910).sole
    expect(full.attributes).to eq(later.reload.attributes)
    expect(full).not_to be_readonly
    evidence = Buildings::LoadEvidence.new(building:, user: nil, year: 1910)
    expect(evidence.census_observations.sole.record.attributes).to eq(full.attributes)
  end
end
