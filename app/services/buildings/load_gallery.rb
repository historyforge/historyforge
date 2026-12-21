# frozen_string_literal: true

module Buildings
  class LoadGallery
    # @param building [Building] The building the caller has authorized for reading.
    # @param ability [Ability] Determines which photographs and nearby buildings can be shown.
    # @return [Hash] :photos contains readable photographs with an attached image in display order.
    #   :nearby contains up to eight readable buildings within 0.1 miles, or none if latitude is missing.
    def self.call(building:, ability:)
      photos = building.photos.accessible_by(ability).joins(:file_attachment)
                       .in_chronological_order.order(:id)
      nearby = if building.lat?
                 building.nearbys(0.1).accessible_by(ability).limit(8).includes(:addresses)
               else
                 []
               end
      { photos:, nearby: }
    end
  end
end
