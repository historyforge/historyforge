# frozen_string_literal: true

# Labels for the media index and detail views.
class MediaDisplay
  attr_reader :title, :date

  # @param asset [Audio, Video, Photograph] The readable media record.
  def initialize(asset)
    @title = asset.title || 'Untitled'
    @date = asset.date_text || ('No date' if asset.is_a?(Photograph))
  end
end
