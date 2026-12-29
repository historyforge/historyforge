# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'AddBuildingCombination' do
  let(:migration) do
    ActiveRecord::Base.connection_pool.migration_context.migrations.index_by(&:name).fetch('AddBuildingCombination')
  end

  it 'adds combination columns without rewriting dated or undated splits or census attachments' do
    locality = create(:locality)
    parent = create(:building, locality:)
    dated = create(:building, locality:, parent:, hive_year: 1911)
    undated = create(:building, locality:, parent:)
    citation = create(:census1910_record, locality:, building: parent)
    connection = Building.connection

    ActiveRecord::Migration.suppress_messages do
      migration.migrate(:down)
      migration.migrate(:up)
    end

    expect(connection.table_exists?(:building_transitions)).to be(false)
    expect(dated.reload).to have_attributes(parent:, hive_year: 1911, combined_into_id: nil, combined_year: nil)
    expect(undated.reload).to have_attributes(parent:, hive_year: nil, combined_into_id: nil, combined_year: nil)
    expect(citation.reload.building).to eq(parent)
  end
end
