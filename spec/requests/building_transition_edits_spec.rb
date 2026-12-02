# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building transition edits', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:locality) { create(:locality) }
  let(:building) { create(:building, :reviewed, locality:) }
  let(:predecessor) { create(:building, :reviewed, locality:) }
  let(:builder) { create(:builder) }

  def split_from(record, year = 1911)
    [{ predecessor_ids: [record.id], transition_type: 'split', effective_year: year }]
  end

  it 'creates a building with a predecessor and preserves both records' do
    sign_in builder

    expect do
      post buildings_path, params: {
        building: {
          name: '317 Hillview Pl', locality_id: locality.id,
          addresses_attributes: [{ is_primary: true, house_number: '317', name: 'Hillview', suffix: 'Pl' }],
          predecessor_groups_attributes: split_from(predecessor),
        },
      }
    end.to change(BuildingTransition, :count).by(1)

    successor = Building.find_by!(name: '317 Hillview Pl')
    expect(response).to redirect_to(building_path(successor))
    expect(successor.incoming_transitions.sole).to have_attributes(predecessor:, effective_year: 1911)
    expect(predecessor.reload.outgoing_transitions.sole.successor).to eq(successor)
  end

  it 'rejects a cycle submitted by an editor and rolls back the rest of the building edit' do
    sign_in builder
    building.incoming_transitions.create!(predecessor:, transition_type: 'split')
    original_name = predecessor.name

    patch building_path(predecessor), params: {
      building: {
        name: 'Uncommitted name', predecessor_revision: predecessor.predecessor_revision,
        predecessor_groups_attributes: split_from(building),
      },
    }

    expect(response.body).to include('would create a cycle')
    expect(predecessor.reload.name).to eq(original_name)
    expect(predecessor.incoming_transitions).to be_empty
    expect(building.reload.incoming_transitions.sole.predecessor).to eq(predecessor)
  end

  it 'lets the mini-map update coordinates without resubmitting the predecessor form' do
    sign_in builder
    link = building.incoming_transitions.create!(predecessor:, transition_type: 'split', effective_year: 1911)

    patch building_path(building, format: :json), params: { building: { lat: 42.441, lon: -76.501 } }, as: :json

    expect(response).to have_http_status(:ok)
    expect(building.reload).to have_attributes(lat: 42.441, lon: -76.501)
    expect(building.incoming_transitions.sole).to eq(link)
    expect(link.reload.effective_year).to eq(1911)
  end

  it 'does not let a guest search editor-only predecessor options or change a split' do
    link = building.incoming_transitions.create!(predecessor:, transition_type: 'split')

    get predecessor_options_buildings_path, params: { building_id: building.id, locality_id: locality.id, term: 'Hillview' }
    expect(response).to have_http_status(:redirect)

    patch building_path(building), params: {
      building: { predecessor_revision: building.predecessor_revision, predecessor_groups_attributes: split_from(building) },
    }

    expect(response).to have_http_status(:redirect)
    expect(link.reload.predecessor).to eq(predecessor)
  end
end
