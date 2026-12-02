# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('db/migrate/20261202000000_add_building_combination')

RSpec.describe AddBuildingCombination do
  it 'adds combination columns without rewriting dated or undated splits or census attachments' do
    locality = create(:locality)
    parent = create(:building, locality:)
    dated = create(:building, locality:, parent:, hive_year: 1911)
    undated = create(:building, locality:, parent:)
    citation = create(:census1910_record, locality:, building: parent)
    connection = Building.connection

    ActiveRecord::Migration.suppress_messages do
      described_class.new.migrate(:down)
      described_class.new.migrate(:up)
    end

    expect(connection.table_exists?(:building_transitions)).to be(false)
    expect(dated.reload).to have_attributes(parent:, hive_year: 1911, combined_into_id: nil, combined_year: nil)
    expect(undated.reload).to have_attributes(parent:, hive_year: nil, combined_into_id: nil, combined_year: nil)
    expect(citation.reload.building).to eq(parent)
  end
end
