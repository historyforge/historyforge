# frozen_string_literal: true

module Buildings
  # Redirects readers to a resized photograph using the existing style and device parameters.
  class PhotoVariantsController < ApplicationController
    def show
      authorize! :read, Building
      photo = Photograph.find(params[:id])
      authorize! :read, photo
      dimensions = ResizeToFit.call(style: params[:style], device: params[:device])
      redirect_to photo.file.variant(resize_to_fit: dimensions)
    end
  end
end
