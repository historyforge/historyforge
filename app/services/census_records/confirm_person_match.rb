# frozen_string_literal: true

module CensusRecords
  # Confirms a Match form's unlinked-to-linked transition against the current row.
  class ConfirmPersonMatch
    # @param record [CensusRecord] The persisted row selected by the requested schedule and ID.
    # @param person_id [String, Integer, nil] The Person ID submitted by the form.
    # @param ability [Ability] The current operator's permissions.
    # @param from_person [Boolean] Whether the form came from the editable Person detail page.
    # @return [Symbol] :linked, :already_linked, :person_unavailable, or :invalid with errors on the row.
    def self.call(record:, person_id:, ability:, from_person:)
      record.with_lock do
        ability.authorize!(:read, record)
        ability.authorize!(:update, record)
        ability.authorize!(:review, record) unless from_person

        identifier = person_id.to_s
        next :person_unavailable unless /\A[0-9]+\z/.match?(identifier)

        person = Person.find_by(id: Integer(identifier, 10))
        next :person_unavailable unless person

        ability.authorize!(:read, person)
        ability.authorize!(:update, person) if from_person
        next :already_linked if record.person_id

        record.update(person:) ? :linked : :invalid
      end
    end
  end
end
