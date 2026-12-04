# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Map overlay localities', type: :request do
  it 'uses the selected locality for both maps and shows all active overlays after clearing it' do
    city = create(:locality, name: 'City of Ithaca', short_name: 'Ithaca')
    town = create(:locality, name: 'Town of Dryden', short_name: 'Dryden')
    building = create(:building, :reviewed, locality: city)
    city_overlay = MapOverlay.create!(name: 'Ithaca atlas', active: true, localities: [city])
    town_overlay = MapOverlay.create!(name: 'Dryden atlas', active: true, localities: [town])
    shared_overlay = MapOverlay.create!(name: 'County atlas', active: true, localities: [city, town])
    unassigned_overlay = MapOverlay.create!(name: 'Unassigned atlas', active: true)
    MapOverlay.create!(name: 'Inactive atlas', active: false, localities: [city, town])

    put set_locality_path(city)
    expect(overlay_ids(forge_path, '#forge')).to contain_exactly(city_overlay.id, shared_overlay.id)
    expect(overlay_ids(building_path(building), '#miniforge')).to contain_exactly(city_overlay.id, shared_overlay.id)

    put set_locality_path(town)
    expect(overlay_ids(forge_path, '#forge')).to contain_exactly(town_overlay.id, shared_overlay.id)
    expect(overlay_ids(building_path(building), '#miniforge')).to contain_exactly(town_overlay.id, shared_overlay.id)

    put reset_localities_path
    all_active = [city_overlay.id, town_overlay.id, shared_overlay.id, unassigned_overlay.id]
    expect(overlay_ids(forge_path, '#forge')).to match_array(all_active)
    expect(overlay_ids(building_path(building), '#miniforge')).to match_array(all_active)
  end

  def overlay_ids(path, selector)
    get path
    expect(response).to have_http_status(:ok)
    map = Nokogiri::HTML(response.body).at_css(selector)
    JSON.parse(map['data-initial-state']).fetch('layers').fetch('layers').pluck('id')
  end
end
