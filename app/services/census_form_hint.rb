# frozen_string_literal: true

require 'concurrent/map'

# Census hint definitions come from the year model and census-hints translations.
# Only the current view can resolve the image URLs for a particular request.
class CensusFormHint
  HINTS = Concurrent::Map.new
  private_constant :HINTS

  # @param field [Symbol] A field from the census form definition.
  # @param type [Symbol, nil] The configured Simple Form input type.
  # @return [ActiveSupport::SafeBuffer, false] Trusted hint HTML or false to disable the hint.
  def self.generate(form, field, type)
    klass = form.object.class
    # Locale files can change independently of the model code during development.
    hint = if Rails.application.config.enable_reloading
             new(klass, field, type)
           else
             HINTS.compute_if_absent([klass, field, type, I18n.locale]) { new(klass, field, type) }
           end
    hint.render(form.template)
  end

  def initialize(klass, field, type)
    column = formatted_column(klass::COLUMNS[field], klass.year)
    text = Translator.translate(klass, field, 'hints') || Translator.translate(klass, type || 'string', 'hints')
    @prefix = "#{column}#{text}".freeze if column.present? || text.present?
    @image = klass::IMAGES[field]
    @show_unknown = show_unknown?(klass.year, field, type)
    freeze
  end

  # @return [ActiveSupport::SafeBuffer, false] A fresh buffer for each form with a hint.
  def render(template)
    return false unless @prefix

    html = @prefix.dup
    html << "<br />#{template.image_tag(@image)}" if @image
    if @show_unknown
      html << "<br /><hr />The scribble for &ldquo;Unknown&rdquo; often looks like this:<br />#{template.image_tag('unknown-scribble.png')}"
    end
    html.html_safe
  end

  private

  def formatted_column(name, year)
    name_for_column = year == 1950 ? 'Item' : 'Column'
    case name
    when nil
      nil
    when /-/
      "<u>#{name_for_column}s #{name}</u><br />"
    when String
      name.length > 1 ? "<u>#{name}</u><br />" : "<u>#{name_for_column} #{name}</u><br />"
    else
      "<u>#{name_for_column} #{name}</u><br />"
    end
  end

  def show_unknown?(year, field, type)
    return false if year >= 1940
    return false if field =~ /name|head|house|page|line_|apartment|dwelling|family|occupation|code|post_office|misfortune|person_id/

    %i[integer radio_buttons radio_buttons_other].include?(type) || type.blank?
  end
end
