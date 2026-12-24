# frozen_string_literal: true

module People
  class RefreshCensusEstimates
    def refresh_connection
      from_id, to_id = record.saved_change_to_person_id
      # A merge can delete the previous Person before the census change commits.
      person_from = Person.find_by(id: from_id) if from_id
      person_to = Person.find_by(id: to_id) if to_id

      if person_to
        refresh_person(person_to)
        person_to.audit_logs.create(message: "Connected to #{record.year} Census Record for #{record.name}")
      end

      if person_from
        person_from.audit_logs.create(message: "Disconnected from #{record.year} Census Record for #{record.name}")
        refresh_person(person_from)
      end
    end

    def refresh_birth_year
      return unless record.person_id

      person = Person.find_by(id: record.person_id)
      return unless person&.is_birth_year_estimated?

      person.birth_year = person.estimated_birth_year
      person.save if person.will_save_change_to_birth_year?
    end

    # Refreshes estimated values using only the evidence surviving a committed deletion.
    # @raise [ActiveRecord::RecordInvalid] if the linked Person cannot be saved
    def refresh_after_deletion
      return unless record.person_id

      # The Person may have been deleted in the same transaction.
      person = Person.find_by(id: record.person_id)
      return unless person

      assign_estimates(person)
      person.save! if person.changed?
    end

    private

    attr_reader :record

    def initialize(record:)
      @record = record
    end

    def refresh_person(person)
      assign_estimates(person)
      person.save
    end

    def assign_estimates(person)
      person.is_birth_year_estimated ||= !person.birth_year
      person.is_pob_estimated ||= !person.pob
      person.birth_year = person.estimated_birth_year if person.is_birth_year_estimated?
      person.pob = CensusEstimates.birthplace(records: person.census_records) if person.is_pob_estimated?
    end
  end
end
