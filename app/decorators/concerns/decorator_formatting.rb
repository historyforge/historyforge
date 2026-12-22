# frozen_string_literal: true

module DecoratorFormatting
  def format_name(...)
    RecordDisplayName.call(...)
  end

  def name
    format_name(
      first_name: object.first_name,
      middle_name: object.middle_name,
      last_name: object.last_name,
      name_prefix: object.name_prefix,
      name_suffix: object.name_suffix
    )
  end
end
