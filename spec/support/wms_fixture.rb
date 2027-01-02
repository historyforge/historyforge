# frozen_string_literal: true

module WmsFixture
  # @return [String] Absolute overlay URL on this example's Capybara server.
  def wms_endpoint
    "#{Capybara.current_session.server.base_url}/mosaics/wms/185"
  end

  # @return [String] A published mosaic template with a fixed revision.
  def xyz_template
    "#{Capybara.current_session.server.base_url}/mosaics/tile/185/{z}/{x}/{y}.png?v=1234567890abcdef12345678"
  end

  # Verify concrete coordinates, the original revision and a decoded tile.
  def expect_xyz_tile(pane)
    expect(page).to have_css("#{pane} img", visible: :all) do |tile|
      tile[:src].match?(%r{/mosaics/tile/185/\d+/\d+/\d+\.png\?v=1234567890abcdef12345678\z}) &&
        tile.evaluate_script("this.naturalWidth === 256 && this.naturalHeight === 256")
    end
  end

  # Wait for Leaflet to request GetMap and Chrome to decode the fixture.
  def expect_wms_tile(pane)
    expect(page).to have_css(%(#{pane} img[src^="#{wms_endpoint}?"][src*="GetMap"]), visible: :all) do |tile|
      tile.evaluate_script("this.naturalWidth === 256 && this.naturalHeight === 256")
    end
  end
end
