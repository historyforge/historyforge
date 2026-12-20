# frozen_string_literal: true

module BulkUpdatesHelper
  # This exists so that bulk update can render the input of a census field outside of the context of its own form.
  # The bulk update form isn't a form_for a specific census record, but an operation that will change all matching
  # values to a new value.
  def bulk_update_field_for(field, form)
    options = CensusYears.form_fields_for(year).options_for(field.to_sym).deep_dup
    options[:collection] = options[:collection].call(form) if options[:collection].respond_to?(:call)
    if options[:as].blank?
      options[:input_html] ||= {}
      options[:input_html].merge!(autocomplete: :off, 'data-controller': 'autocomplete',
                                  'data-autocomplete-url': autocomplete_census_records_path(**census_route_options, attribute: field))
    end
    options
  end

  # Populates the dropdown of available fields for bulk update.
  def census_fields_select
    config = CensusYears.form_fields_for(controller.year)
    config.fields.reject { |field| config.inputs[field].kind_of?(Hash) && config.inputs[field][:as] == :divider }
          .map { |field| [translated_label(resource_class, field), field] }
  end
end
