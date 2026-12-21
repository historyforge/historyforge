# frozen_string_literal: true

module ForgeHelper
  # Renders Action Text and makes bare URLs clickable without leaving the map.
  # @param description [ActionText::RichText] The building description, which may be blank.
  # @return [String, nil] Sanitized HTML for the History tab, or nil for a blank description.
  def forge_description_html(description)
    return if description.blank?

    # Apply the URL allowlist after auto_link adds hrefs.
    linked = auto_link(description.to_s, link: :urls, sanitize: false)
    Loofah.html5_fragment(sanitize(linked)).scrub!(:targetblank).scrub!(:noreferrer).to_html
  end
end
