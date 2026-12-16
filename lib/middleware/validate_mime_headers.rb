# frozen_string_literal: true

# Rejects malformed Accept and Content-Type headers before downstream middleware or routing can parse them.
class ValidateMimeHeaders
  def initialize(app)
    @app = app
  end

  # Uses Rails' MIME parsers and leaves their parsed values cached in the Rack environment.
  # @param env [Hash] the Rack request environment
  # @return [Array] the downstream Rack response or an empty HTTP 400 response
  def call(env)
    request = ActionDispatch::Request.new(env)
    request.content_mime_type
    request.accepts
  rescue ActionDispatch::Http::MimeNegotiation::InvalidType
    [400, { 'content-length' => '0' }, []]
  else
    @app.call(env)
  end
end
