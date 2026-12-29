# frozen_string_literal: true

require 'concurrent/atomic/atomic_reference'

module Buildings
  # Overlay changes expire the installation-wide Building generation after commit.
  # Keep one snapshot per worker and publish the token and layers together.
  module MapLayers
    SNAPSHOT = Concurrent::AtomicReference.new
    private_constant :SNAPSHOT

    # @param generation [String, nil] Token captured before loading this public page.
    # @return [Array<Hash>] Active overlays in map order, ready for JSON encoding.
    def self.call(locality_id:, generation:)
      return MapOverlay.visible_on_map(locality_id).as_json if locality_id || !generation

      snapshot = SNAPSHOT.get
      return snapshot.last if snapshot && snapshot.first == generation

      layers = MapOverlay.visible_on_map(nil).as_json.each(&:freeze).freeze
      SNAPSHOT.set([generation, layers].freeze)
      layers
    end
  end
end
