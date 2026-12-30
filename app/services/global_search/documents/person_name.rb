# frozen_string_literal: true

module GlobalSearch
  module Documents
    # One spelling per matching row, including legacy shortened names.
    # The owner supplies the public result even if is_primary is unset.
    class PersonName < Projection
      def initialize
        super(model: ::PersonName, source_type: 'person_name', destination: ['person', :person_id],
              groups: [['simple', 'A', ::Person::PRIMARY_NAME_ATTRIBUTES]])
      end

      private

      def eligible
        ::PersonName.where(person_id: ::Person.accessible_by(Ability.new(nil), :read).select(:id))
      end
    end
  end
end
