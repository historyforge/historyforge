# frozen_string_literal: true

class NumericInput < SimpleForm::Inputs::NumericInput
  def input(wrapper_options = nil)
    if @builder.is_a?(FormViewBuilder)
      content_tag :div, recorded_value, input_html_options
    else
      super
    end
  end

  private

  def recorded_value
    record = @builder.object
    value = record.public_send(attribute_name)
    return 'Un.' if CensusRecords::UnknownCodes.unknown?(attribute_name, value)
    return 'Under 1' if attribute_name == :age && CensusRecords::DisplayFields.new(record).infant_age_recorded?

    value.to_s.presence || 'blank'
  end
end
