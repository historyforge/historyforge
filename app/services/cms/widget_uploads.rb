# frozen_string_literal: true

class Cms::WidgetUploads
  POLICIES = {
    'Cms::Picture' => MediaUpload::PICTURE,
    'Cms::Document' => MediaUpload::DOCUMENT,
    'Cms::Audio' => MediaUpload::AUDIO
  }.freeze

  # Validate the entire submission before assigning any files. Never let a hidden
  # type field select a different upload policy for a persisted section.
  # @param page [Cms::Page] Page already authorized for creation or update.
  # @param widgets [ActionController::Parameters, Array] Permitted nested attributes.
  # @raise [ActiveRecord::RecordNotFound] A submitted ID does not belong to this page.
  # @raise [MediaUpload::Invalid] The section or file is unsuitable for an upload.
  def self.validate!(page, widgets)
    # Match the three collection shapes accepted by Rails nested attributes.
    unless widgets.is_a?(Array)
      widgets = widgets.key?(:id) ? [widgets] : widgets.values
    end
    existing = page.widgets.index_by { |widget| widget.id.to_s }
    widgets.each do |attributes|
      type = attributes[:type]
      if attributes[:id].present?
        widget = existing.fetch(attributes[:id].to_s) { raise ActiveRecord::RecordNotFound }
        raise MediaUpload::Invalid, 'Cannot change section type.' if attributes.key?(:type) && type != widget.type

        type = widget.type
      end
      next unless attributes.key?(:file)

      policy = POLICIES.fetch(type) { raise MediaUpload::Invalid, 'Invalid file section.' }
      policy.validate!(attributes[:file])
    end
  end
end
