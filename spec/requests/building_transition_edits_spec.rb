# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building transition edits', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:locality) { create(:locality) }
  let(:building) { create(:building, :reviewed, locality:) }
  let(:predecessor) { create(:building, :reviewed, locality:) }
  let(:builder) { create(:builder) }

  def split_from(record, year = 1911)
    { parent_id: record.id, year: }
  end

  it 'creates a building with a predecessor and preserves both records' do
    sign_in builder

    expect do
      post buildings_path, params: {
        building: {
          name: '317 Hillview Pl', locality_id: locality.id,
          addresses_attributes: [{ is_primary: true, house_number: '317', name: 'Hillview', suffix: 'Pl' }],
          split_origin: split_from(predecessor),
        },
      }
    end.to change(Building.where.not(parent_id: nil), :count).by(1)

    successor = Building.find_by!(name: '317 Hillview Pl')
    expect(response).to redirect_to(building_path(successor))
    expect(successor.incoming_history.sole).to have_attributes(predecessor:, effective_year: 1911)
    expect(predecessor.reload.outgoing_history.sole.successor).to eq(successor)
  end

  it 'continues accepting the previous editor split fields during an app upgrade' do
    sign_in builder

    patch building_path(building), params: { building: { parent_id: predecessor.id, hive_year: 1911 } }

    expect(response).to redirect_to(building_path(building))
    expect(building.reload).to have_attributes(parent: predecessor, hive_year: 1911)
  end

  it 'checks read access to each kind of submitted history relationship before saving' do
    sign_in builder
    ability = Ability.new(builder)
    ability.cannot :read, Building, id: predecessor.id
    allow_any_instance_of(Buildings::MainController).to receive(:current_ability).and_return(ability)
    expect(Buildings::Save).not_to receive(:run)

    [
      { split_origin: split_from(predecessor) },
      { parent_id: predecessor.id, hive_year: 1911 },
      { combinations: { '0' => { building_ids: [predecessor.id], year: 1911 } } },
      { combination_destination: { building_id: predecessor.id, year: 1911 } },
    ].each do |history|
      patch building_path(building), params: { building: { name: 'Not saved', **history } }
      expect(response).to redirect_to(root_path)
    end
  end

  it 'rejects a cycle submitted by an editor and rolls back the rest of the building edit' do
    sign_in builder
    building.update!(parent: predecessor)
    original_name = predecessor.name

    patch building_path(predecessor), params: {
      building: {
        name: 'Uncommitted name', history_revision: predecessor.history_revision,
        split_origin: split_from(building),
      },
    }

    expect(response.body).to include('would create a cycle')
    expect(predecessor.reload.name).to eq(original_name)
    expect(predecessor.incoming_history).to be_empty
    expect(building.reload.incoming_history.sole.predecessor).to eq(predecessor)
  end

  it 'lets the mini-map update coordinates without resubmitting the predecessor form' do
    sign_in builder
    building.update!(parent: predecessor, hive_year: 1911)

    patch building_path(building, format: :json), params: { building: { lat: 42.441, lon: -76.501 } }, as: :json

    expect(response).to have_http_status(:ok)
    expect(building.reload).to have_attributes(lat: 42.441, lon: -76.501)
    expect(building).to have_attributes(parent: predecessor, hive_year: 1911)
  end

  it 'retains the submitted predecessor and year when validation fails' do
    sign_in builder
    revision = building.history_revision

    patch building_path(building), params: {
      building: { history_revision: revision, split_origin: split_from(predecessor, 1499) },
    }

    expect(response).to have_http_status(:unprocessable_content)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('input[name="building[history_revision]"]')['value']).to eq(revision)
    expect(page.at_css('input[name="building[split_origin][parent_id]"]')['value']).to eq(predecessor.id.to_s)
    expect(page.at_css('input[name="building[split_origin][year]"]')['value']).to eq('1499')
    expect(page.at_css("[data-predecessor-id='#{predecessor.id}']").text).to include(predecessor.primary_street_address.squish)
    expect(building.reload.parent).to be_nil
  end

  it 'shows the editor recorded splits in year order followed by undated links' do
    undated = create(:building, :reviewed, locality:, parent: building)
    later = create(:building, :reviewed, locality:, parent: building, hive_year: 1930)
    earlier = create(:building, :reviewed, locality:, parent: building, hive_year: 1900)
    sign_in builder

    get edit_building_path(building)

    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    links = page.css('.later-building-row a').map { |link| link['href'] }
    expect(links).to eq([earlier, later, undated].map { |record| building_path(record) })
  end

  it 'records a combination from the earlier dwelling form' do
    sign_in builder
    predecessor.update!(parent: building, hive_year: 1911)

    patch building_path(predecessor), params: {
      building: {
        history_revision: predecessor.history_revision,
        combination_destination: { building_id: building.id, year: '' },
      },
    }

    expect(response).to redirect_to(building_path(predecessor))
    expect(predecessor.reload).to have_attributes(combined_into: building, combined_year: nil, parent: building, hive_year: 1911)
    expect(building.reload.combined_from).to contain_exactly(predecessor)
  end

  it 'preserves a combination added from the other end after the earlier dwelling form opened' do
    sign_in builder
    revision = predecessor.history_revision
    predecessor.update!(combined_into: building, combined_year: 1920)

    patch building_path(predecessor), params: {
      building: {
        history_revision: revision,
        combination_destination: { building_id: '', year: '' },
      },
    }

    expect(response).to have_http_status(:unprocessable_content)
    expect(predecessor.reload).to have_attributes(combined_into: building, combined_year: 1920)
  end

  it 'reports a stale edit when an existing combination predecessor was deleted' do
    sign_in builder
    predecessor.update!(combined_into: building, combined_year: 1920)
    revision = building.history_revision
    original_name = building.name
    predecessor.destroy!

    patch building_path(building), params: {
      building: {
        name: 'Uncommitted name', history_revision: revision,
        combinations: { '0' => { building_ids: [predecessor.id], year: 1920 } },
      },
    }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include('Predecessors changed while you were editing')
    expect(building.reload.name).to eq(original_name)
  end

  it 'reports an out-of-range combination year without changing the previous date' do
    sign_in builder
    predecessor.update!(combined_into: building, combined_year: 1920)

    patch building_path(building), params: {
      building: {
        history_revision: building.history_revision,
        combinations: { '0' => { building_ids: [predecessor.id], year: '2101' } },
      },
    }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include('Combined year is out of range (1500–2100)')
    expect(predecessor.reload).to have_attributes(combined_into: building, combined_year: 1920)
  end

  it 'reports an out-of-range split year without changing the previous date' do
    sign_in builder
    building.update!(parent: predecessor, hive_year: 1911)

    patch building_path(building), params: {
      building: {
        history_revision: building.history_revision,
        split_origin: split_from(predecessor, '1499'),
      },
    }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include('Hive year is out of range')
    expect(building.reload).to have_attributes(parent: predecessor, hive_year: 1911)
  end

  it 'rejects a combination with a building from another locality' do
    sign_in builder
    elsewhere = create(:building, :reviewed)
    original_name = building.name

    patch building_path(building), params: {
      building: {
        name: 'Uncommitted name', history_revision: building.history_revision,
        combination_destination: { building_id: elsewhere.id, year: 1920 },
      },
    }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include('must be a building in the same locality')
    expect(building.reload).to have_attributes(name: original_name, combined_into_id: nil, combined_year: nil)
  end

  it 'does not let a guest search editor-only predecessor options or change a split' do
    building.update!(parent: predecessor)

    get predecessor_options_buildings_path, params: { locality_id: locality.id, term: 'Hillview' }
    expect(response).to have_http_status(:redirect)

    get predecessor_options_buildings_path, params: { building_id: building.id, locality_id: locality.id, term: 'Hillview' }
    expect(response).to have_http_status(:redirect)

    patch building_path(building), params: {
      building: { history_revision: building.history_revision, split_origin: split_from(building) },
    }

    expect(response).to have_http_status(:redirect)
    expect(building.reload.parent).to eq(predecessor)
  end
end
