require 'json'
require 'net/http'
require 'uri'

# Reads the registry's top-level manifest digest for a commit's amd64 release.
# Anonymous lookup is available only for public packages.
class GhcrRelease
  HOST = 'ghcr.io'.freeze
  REVISION = /\A[a-f0-9]{40}\z/
  DIGEST = /\Asha256:[a-f0-9]{64}\z/
  REPOSITORY = %r{\Aghcr\.io/([a-z0-9]+(?:[._-]+[a-z0-9]+)*(?:/[a-z0-9]+(?:[._-]+[a-z0-9]+)*)+)\z}
  MANIFEST_TYPES = %w[
    application/vnd.oci.image.index.v1+json
    application/vnd.oci.image.manifest.v1+json
    application/vnd.docker.distribution.manifest.list.v2+json
    application/vnd.docker.distribution.manifest.v2+json
  ].freeze

  class Error < StandardError; end

  attr_reader :tagged_image

  # @param repository [String] an untagged, lowercase ghcr.io image repository
  # @param revision [String] the full source commit SHA
  def initialize(repository, revision)
    path = REPOSITORY.match(repository.to_s)
    raise Error, 'Commit lookup requires a ghcr.io image repository. Supply an explicit image digest for other registries.' unless path
    raise Error, 'Release lookup requires a full commit SHA.' unless REVISION.match?(revision)

    @repository = repository
    @path = path[1]
    @tag = "#{revision}-linux-amd64"
    @tagged_image = "#{repository}:#{@tag}"
  end

  # @param credentials [Array<String>, nil] publisher login and token, or nil for anonymous pull
  # @return [String, nil] immutable digest reference, or nil when the registry confirms absence
  # @raise [Error] on failed authentication, failed transport, or an invalid digest
  def resolve(credentials: nil)
    request = Net::HTTP::Get.new("/v2/#{@path}/manifests/#{@tag}", 'Accept' => MANIFEST_TYPES.join(', '))
    request['Authorization'] = "Bearer #{bearer_token(credentials)}"
    response = send_request(request)
    return if response.code == '404' && missing_manifest?(response.body)
    raise Error, "GHCR manifest lookup for #{tagged_image} returned HTTP #{response.code}." unless response.code == '200'

    digest = response['Docker-Content-Digest']
    raise Error, "GHCR returned an invalid manifest digest for #{tagged_image}." unless DIGEST.match?(digest)

    "#{@repository}@#{digest}"
  end

  private

  # The publishing scope permits lookup before the first version has been pushed.
  def bearer_token(credentials)
    access = credentials ? 'pull,push' : 'pull'
    query = URI.encode_www_form(service: HOST, scope: "repository:#{@path}:#{access}")
    request = Net::HTTP::Get.new("/token?#{query}")
    request.basic_auth(*credentials) if credentials
    response = send_request(request)
    unless response.code == '200'
      hint = credentials ? '' : ' Check that the package exists and is public.'
      raise Error, "GHCR token request for #{@repository} returned HTTP #{response.code}.#{hint}"
    end

    payload = JSON.parse(response.body.to_s)
    token = payload['token'] if payload.is_a?(Hash)
    raise Error, "GHCR returned an invalid token for #{@repository}." unless token.is_a?(String) && token.match?(/\A[!-~]+\z/)

    token
  rescue JSON::ParserError
    raise Error, "GHCR returned an invalid token response for #{@repository}."
  end

  # Only the registry's structured unknown-name/manifest response permits a push.
  def missing_manifest?(body)
    payload = JSON.parse(body.to_s)
    errors = payload['errors'] if payload.is_a?(Hash)
    errors.is_a?(Array) && errors.any? && errors.all? do |error|
      error.is_a?(Hash) && %w[MANIFEST_UNKNOWN NAME_UNKNOWN].include?(error['code'])
    end
  rescue JSON::ParserError
    false
  end

  def send_request(request)
    Net::HTTP.start(HOST, 443, use_ssl: true, open_timeout: 10, read_timeout: 20, max_retries: 0) do |http|
      http.request(request)
    end
  rescue SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError => e
    raise Error, "GHCR request for #{tagged_image} failed (#{e.class})."
  end
end
