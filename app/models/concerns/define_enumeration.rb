# frozen_string_literal: true

module DefineEnumeration
  extend ActiveSupport::Concern
  included do
    class_attribute :enumerations, default: []
    class_attribute :strict_enumerations, instance_accessor: false, default: {}

    # Defines an enumerated list for use by the model. Most such lists are of census codes, such as M or F, B and W.
    # Strict means only allow values on the list for this attribute.
    def self.define_enumeration(name, values, strict: false, **options)
      choices = values.deep_dup
      define_singleton_method("#{name}_choices") { choices.deep_dup }
      self.enumerations |= [name]

      return unless strict

      inherited_validation = strict_enumerations.key?(name)
      self.strict_enumerations = strict_enumerations.merge(name => choices)

      # The inherited validator uses the choices for the record's class and retains its original condition.
      return if inherited_validation

      validates_inclusion_of name, in: ->(record) { record.class.strict_enumerations.fetch(name) }, if: options[:if]
    end
  end
end
