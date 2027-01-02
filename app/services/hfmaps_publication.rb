# frozen_string_literal: true

require 'net/http'

# Converts reviewed HFMaps overlay URLs without fetching arbitrary editor-supplied hosts.
class HfmapsPublication
  ORIGIN = 'https://maps.historyforge.net'
  SOURCE = %r{\A#{Regexp.escape(ORIGIN)}/(maps|mosaics)/(?:wms/([1-9]\d*)(?:\?([^#]+))?|tile/([1-9]\d*)/\{z\}/\{x\}/\{y\}\.png)\z}
  REVISION = /\A[0-9a-f]{24}\z/
  CAPABILITIES = 'service=WMS&request=GetCapabilities&version=1.1.1'
  Change = Data.define(:id, :original, :replacement, :revision)

  # @return [Array<Change>] Proposed changes only. Inspect skipped overlays before publishing.
  def preview
    MapOverlay.where('url LIKE ?', "#{ORIGIN}/%").filter_map do |overlay|
      change = proposal(overlay)
      warn "Skipping overlay #{overlay.id}: unsupported URL, custom layers or no public revision" unless change
      change
    end
  end

  # @param approvals [Hash<Integer, String>] Overlay IDs and revisions from a reviewed preview.
  # @return [Array<Change>] Published URLs. Resolve revisions before taking any database locks.
  def publish!(approvals)
    changes = approvals.sort.map do |id, revision|
      change = proposal(MapOverlay.find(id))
      raise "Overlay #{id} has no matching public revision. Preview again." unless change && change.revision == revision

      change
    end
    MapOverlay.transaction do
      changes.each do |change|
        overlay = MapOverlay.lock.find(change.id)
        unless overlay.url == change.original && overlay.layers_param.blank?
          raise "Overlay #{change.id} changed during publication"
        end

        overlay.update!(url: change.replacement)
      end
    end
    changes
  end

  private

  def proposal(overlay)
    match = SOURCE.match(overlay.url)
    return unless match && overlay.layers_param.blank?

    kind, wms_id, query, tile_id = match.captures
    return if query && query.downcase.split('&', -1).sort != CAPABILITIES.downcase.split('&').sort

    id = wms_id || tile_id
    uri = URI("#{ORIGIN}/#{kind}/wms/#{id}?#{CAPABILITIES}")
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 15) do |http|
      http.get(uri.request_uri)
    end
    response.value
    revision = response['MapWarper-Image-Version']
    return unless revision
    raise "Invalid HFMaps revision for overlay #{overlay.id}" unless REVISION.match?(revision)

    Change.new(overlay.id, overlay.url, "#{ORIGIN}/#{kind}/tile/#{id}/{z}/{x}/{y}.png?v=#{revision}", revision)
  end
end
