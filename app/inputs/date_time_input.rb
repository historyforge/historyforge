# frozen_string_literal: true

class DateTimeInput < SimpleForm::Inputs::DateTimeInput

  def input(wrapper_options={})
    if @builder.is_a?(FormViewBuilder)
      text = @builder.display_value(attribute_name)
      text && text.strftime('%m/%d/%Y') || 'None'
    else
      super
    end
  end

end
