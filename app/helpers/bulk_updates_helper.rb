# frozen_string_literal: true

# Builds the field selector and inputs for census bulk edits.
module BulkUpdatesHelper
  # Adapts a census field for the From and To inputs in the bulk update form.
  # @param field [String, Symbol] census form field
  # @param form [SimpleForm::FormBuilder] bulk update form
  # @return [Hash] input options without the census form's fixed input ID
  def bulk_update_field_for(field, form)
    options = "Census#{year}FormFields".safe_constantize.options_for(field.to_sym).deep_dup
    options[:collection] = options[:collection].call(form) if options[:collection].respond_to?(:call)
    input_html = options[:input_html] ||= {}
    input_html.delete(:id)
    if options[:as].blank?
      input_html.merge!(autocomplete: :off, 'data-controller': 'autocomplete',
                        'data-autocomplete-url': "/census/#{year}/autocomplete?attribute=#{field}")
    end
    options
  end

  # Populates the dropdown of available fields for bulk update.
  def census_fields_select
    year = controller.year
    fields = "Census#{year}FormFields".safe_constantize.fields.dup
    inputs = "Census#{year}FormFields".safe_constantize.inputs.dup
    fields.reject { |field| inputs[field].kind_of?(Hash) && inputs[field][:as] == :divider }
          .map { |field| [translated_label(resource_class, field), field] }
  end
end
