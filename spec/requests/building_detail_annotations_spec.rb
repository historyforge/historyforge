# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building detail annotations', type: :request do
  let(:building) { create(:building, :reviewed, annotations_legacy: 'From the handwritten ledger') }

  it 'shows legacy notes without loading an empty annotation collection' do
    path = building_path(building)
    queries = []
    listener = ->(event) { queries << event.payload.fetch(:sql) }
    ActiveSupport::Notifications.subscribed(listener, 'sql.active_record') { get path }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.text).to include('From the handwritten ledger')
    expect(queries.grep(/FROM "?annotations"?/i)).to contain_exactly(
      a_string_matching(/EXISTS .* FROM annotations .* FROM "buildings"/i)
    )
  end

  it 'retains the overlay headings, text and chronological order alongside legacy notes' do
    later = MapOverlay.create!(name: 'Later atlas', year_depicted: 1920)
    earlier = MapOverlay.create!(name: 'Earlier atlas', year_depicted: 1890)
    building.annotations.create!(map_overlay: later, annotation_text: 'Brick addition')
    building.annotations.create!(map_overlay: earlier, annotation_text: 'Wood frame')

    get building_path(building)

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.text).to include('From the handwritten ledger')
    expect(response.parsed_body.css('h6').map { |heading| [heading.text, heading.next_element.text] })
      .to include(['Earlier atlas', 'Wood frame'], ['Later atlas', 'Brick addition'])
    expect(response.parsed_body.text.index('Earlier atlas')).to be < response.parsed_body.text.index('Later atlas')
  end
end
