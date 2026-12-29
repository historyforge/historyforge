# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building detail association lookups', type: :request do
  let!(:building) { create(:building, :reviewed, architects: []) }

  def detail_queries
    queries = []
    capture = ->(event) { queries << event.payload.fetch(:sql) }
    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') { get building_path(building) }
    expect(response).to have_http_status(:ok)
    queries
  end

  it 'skips separate loads of absent recordings, videos, narratives and architects' do
    expect(detail_queries.grep(/FROM "(audios|videos|narratives|architects)"/)).to be_empty
  end

  it 'skips both history collections when there are no split or combination links' do
    expect(detail_queries.grep(/WHERE "buildings"."(parent_id|combined_into_id)" =/)).to be_empty
  end

  it 'loads readable predecessors even when there are no split children' do
    predecessor = create(:building, :reviewed, locality: building.locality, combined_into: building, combined_year: 1920)
    get building_path(building)
    link = response.parsed_body.at_css("a[href='#{building_path(predecessor)}']")
    expect(link.text).to include('Combined from')
    expect(link.parent.text).to include('1920')
  end

  it 'still renders linked architects in name order' do
    building.update!(architects_list: 'William Henry Miller, Jane Smith')
    get building_path(building)
    expect(response.parsed_body.text).to include('Jane Smith, William Henry Miller')
  end
end
