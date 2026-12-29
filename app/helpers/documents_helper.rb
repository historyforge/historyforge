# frozen_string_literal: true

module DocumentsHelper
  # @param url [String] Stored external destination from the library.
  # @return [Boolean] Whether this is an absolute HTTP(S) link without credentials.
  def document_web_url?(url)
    uri = URI.parse(url)
    uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil?
  rescue URI::InvalidURIError
    false
  end
end
