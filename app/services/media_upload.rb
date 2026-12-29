# frozen_string_literal: true

# Validates form uploads before Active Storage can resolve a signed ID or build a blob.
class MediaUpload
  class Invalid < StandardError; end

  attr_reader :types, :limit

  def initialize(types, limit)
    @types = types.freeze
    @limit = limit
  end

  PICTURE = new(%w[image/jpeg image/png], 10.megabytes)
  DOCUMENT = new(%w[application/pdf], 25.megabytes)
  AUDIO = new(%w[audio/mpeg audio/x-wav], 50.megabytes)

  # @param file [ActionDispatch::Http::UploadedFile] Multipart bytes from the request.
  # @raise [Invalid] A reference, empty file, oversized file or mismatched signature.
  def validate!(file)
    self.class.require_file!(file)
    raise Invalid, "File must be between 1 byte and #{limit / 1.megabyte} MiB." unless file.size.between?(1, limit)

    detected = Marcel::MimeType.for(file.tempfile)
    unless types.include?(detected) && detected == Marcel::MimeType.for(name: file.original_filename)
      raise Invalid, "File contents and extension must match one of #{types.join(', ')}."
    end
  end

  # @raise [Invalid] Download links and signed blob IDs are never write credentials.
  def self.require_file!(file)
    raise Invalid, 'Select a file to upload.' unless file.is_a?(ActionDispatch::Http::UploadedFile)
  end
end
