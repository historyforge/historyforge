# frozen_string_literal: true

class PhotographsController < MediaController
  include MultipartUploads
  self.model_class = Photograph
  self.model_association = :photos

  private

  # Only accept new image bytes, including on nested contribution routes.
  def resource_params
    super.tap do |attributes|
      MediaUpload::PICTURE.validate!(attributes[:file]) if attributes.key?(:file)
    end
  end
end
