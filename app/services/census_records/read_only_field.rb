# frozen_string_literal: true

require 'concurrent/map'

module CensusRecords
  # Simple Form wrapper for Census detail pages. CensusFormGenerator evaluates
  # permissions and record predicates before passing each visible field here.
  module ReadOnlyField
    PREFIXES = Concurrent::Map.new
    private_constant :PREFIXES

    # @param input [SimpleForm::Inputs::Base] The current record's display input.
    # @return [ActiveSupport::SafeBuffer] A fresh row with the recorded value and request-specific hint.
    def self.render(input)
      html = prefix(input).dup
      # Match Simple Form's wrapper contract. The input formatter supplies rendered HTML.
      html.safe_concat(input.input.to_s)
      if input.has_hint?
        tag = input.input_type == :boolean ? :div : :small
        html << input.template.content_tag(tag, input.hint, **input.options.fetch(:hint_html), class: 'hint-bubble')
      end
      html.safe_concat('</div>') if input.input_type == :boolean
      html.safe_concat('</div></div>')
    end

    # Only the opening tags and translated label are static for a schedule.
    # Locale files can change independently of model code during development.
    def self.prefix(input)
      return build_prefix(input) if Rails.application.config.enable_reloading

      key = [input.object.class, input.attribute_name, I18n.locale]
      PREFIXES.compute_if_absent(key) { build_prefix(input).freeze }
    end
    private_class_method :prefix

    def self.build_prefix(input)
      label = case input.input_type
              when :boolean
                input.template.content_tag(:label, input.label_text, class: 'col-sm-6')
              when :radio_buttons
                input.label(class: 'col-sm-6 col-form-label pt-0')
              when :string, :text, :integer
                input.label
              else
                raise ArgumentError, "Unsupported read-only Census input: #{input.input_type}"
              end
      css = ['form-group row', *input.additional_classes, input.input_class].join(' ')
      attrs = input.options.fetch(:wrapper_html, {}).merge(class: css)
      html = %(<div #{input.template.tag.attributes(**attrs)}>#{label}<div class="col-sm-6">).html_safe
      html.safe_concat('<div class="form-check">') if input.input_type == :boolean
      html
    end
    private_class_method :build_prefix
  end
end
