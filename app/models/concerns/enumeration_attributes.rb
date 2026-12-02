# frozen_string_literal: true

module EnumerationAttributes
  def define_enumeration(name, values, strict=false)
    choices = values.deep_dup
    define_singleton_method("#{name}_choices") { choices.deep_dup }
    validates_inclusion_of name, in: values if strict
  end
end
