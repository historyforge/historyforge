# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Buildings::LoadEvidence do
  it 'keeps census observations tied to the recorded dwelling, with nullable transcribed addresses' do
    parent = create(:building, :reviewed)
    child = create(:building, :reviewed, locality: parent.locality, parent:, hive_year: 1920)
    original_row = create(
      :census1910_record,
      building: parent, locality: parent.locality, reviewed_at: Time.current,
      street_house_number: '115', street_name: 'Mechanic', street_suffix: 'St',
    )
    later_row = create(
      :census1920_record,
      building: child, locality: parent.locality, reviewed_at: Time.current,
      street_house_number: nil, street_name: nil,
    )

    evidence = described_class.new(building: child, user: nil)

    original, later = evidence.census_observations
    expect(original).to have_attributes(
      year: 1910, record_id: original_row.id, origin_building_id: parent.id, recorded_address: '115 Mechanic St',
    )
    expect(later).to have_attributes(
      year: 1920, record_id: later_row.id, origin_building_id: child.id, recorded_address: nil,
    )
    expect(evidence.census_observations.size).to eq(2)
  end
end
