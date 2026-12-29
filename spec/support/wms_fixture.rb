# frozen_string_literal: true

module WmsFixture
  # @return [String] Absolute overlay URL on this example's Capybara server.
  def wms_endpoint
    "#{Capybara.current_session.server.base_url}/mosaics/wms/185"
  end

  # Wait for Leaflet to request GetMap and Chrome to decode the fixture.
  def expect_wms_tile(pane)
    expect(page).to have_css(%(#{pane} img[src^="#{wms_endpoint}?"][src*="GetMap"]), visible: :all) do |tile|
      tile.evaluate_script("this.naturalWidth === 256 && this.naturalHeight === 256")
    end
  end
end
