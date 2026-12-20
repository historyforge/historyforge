# frozen_string_literal: true

# Builds the field selector and inputs for census bulk edits.
module BulkUpdatesHelper
  # Adapts a census field for the From and To inputs in the bulk update form.
  # @param field [String, Symbol] census form field
  # @param form [SimpleForm::FormBuilder] bulk update form
  # @return [Hash] input options without the census form's fixed input ID
  def bulk_update_field_for(field, form)
    options = census_definition.form_fields.options_for(field.to_sym).deep_dup
    options[:collection] = options[:collection].call(form) if options[:collection].respond_to?(:call)
    input_html = options[:input_html] ||= {}
    input_html.delete(:id)
    if options[:as].blank?
      options[:input_html] ||= {}
      options[:input_html].merge!(autocomplete: :off, 'data-controller': 'autocomplete',
                                  'data-autocomplete-url': autocomplete_census_records_path(**census_route_options, attribute: field))
    end
    options
  end

  # Populates the dropdown of available fields for bulk update.
  def census_fields_select
    config = census_definition.form_fields
    config.fields.reject { |field| config.inputs[field].kind_of?(Hash) && config.inputs[field][:as] == :divider }
          .map { |field| [translated_label(resource_class, field), field] }
  end
end
