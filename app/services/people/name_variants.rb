# frozen_string_literal: true

module People
  # Maintains searchable name rows for a Person's preferred name and distinct variants.
  # See docs/person-name-variants.md for the search and editorial role of legacy rows.
  class NameVariants
    # Name parts may be split differently across records with the same display name.
    # @param left [Person, PersonName, CensusRecord]
    # @param right [Person, PersonName, CensusRecord]
    # @return [Boolean] Whether both records represent the same name variant.
    def self.same_name?(left, right)
      (left.first_name == right.first_name && left.last_name == right.last_name) || left.name == right.name
    end

    def initialize(person)
      @person = person
    end

    # @return [Array<PersonName>] One representative of each non-preferred name.
    def variants
      remaining_names.each_with_object([]) do |name, variants|
        next if name.same_name_as?(person) || variants.any? { |variant| variant.same_name_as?(name) }

        variants << name
      end
    end

    # @param record [CensusRecord, Person, PersonName] The source of the name evidence.
    # @return [PersonName, nil] A new unsaved variant when the name is distinct.
    def build_from(record)
      return if self.class.same_name?(person, record) || remaining_names.any? { |name| name.same_name_as?(record) }

      person.names.build(record.attributes.slice(*Person::PRIMARY_NAME_ATTRIBUTES).merge(is_primary: false))
    end

    # Validates the pending edits to variant identity. Existing duplicate rows
    # and changed preferred names can still be saved during editorial work.
    def validate_variant_changes
      changed_names = person.names.target.reject(&:marked_for_destruction?).select do |name|
        name.first_name.present? && name.last_name.present? &&
          (name.new_record? || Person::NAME_VARIANT_ATTRIBUTES.any? { |part| name.will_save_change_to_attribute?(part) })
      end
      return unless changed_names.any? { |name| duplicates_variant?(name) }

      person.errors.add(:base, 'A name variant has the same first and last name as the preferred name or another variant.')
    end

    # Synchronizes the preferred search row on editorial name changes or when
    # the matching search row is removed through nested attributes.
    def sync_preferred
      return unless preferred_changed? || removing_preferred_row?

      attributes = person.attributes.slice(*Person::PRIMARY_NAME_ATTRIBUTES)
      available = remaining_names
      return if available.any? { |name| name.attributes.slice(*Person::PRIMARY_NAME_ATTRIBUTES) == attributes }

      matching = available.find { |name| name.first_name == person.first_name && name.last_name == person.last_name } ||
                 available.find { |name| name.name == person.name }
      if matching
        matching.assign_attributes(attributes)
      else
        person.names.build(attributes.merge(is_primary: available.none?(&:is_primary?)))
      end
    end

    private

    attr_reader :person

    def duplicates_variant?(candidate)
      candidate.same_name_as?(person) ||
        remaining_names.any? { |name| name != candidate && name.same_name_as?(candidate) }
    end

    def remaining_names
      person.names.reject(&:marked_for_destruction?)
    end

    def preferred_changed?
      person.new_record? || Person::PRIMARY_NAME_ATTRIBUTES.any? { |attribute| person.will_save_change_to_attribute?(attribute) }
    end

    def removing_preferred_row?
      person.names.target.any? { |name| name.marked_for_destruction? && name.same_name_as?(person) }
    end
  end
end
