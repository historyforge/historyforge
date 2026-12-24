# frozen_string_literal: true

module People
  class RefreshCensusEstimates
    BIRTH_YEAR_FIELDS = %w[age age_months birth_month birth_year].freeze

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

    # Recalculates only estimates whose source fields changed in a committed update.
    # A reassignment is handled by the connection callback for both affected People.
    # @raise [ActiveRecord::RecordInvalid] if the linked Person cannot be saved
    def refresh_after_correction
      return unless record.person_id && !record.saved_change_to_person_id?

      changes = record.previous_changes
      birth_year = changes.keys.intersect?(BIRTH_YEAR_FIELDS)
      birthplace = changes.key?('pob')
      return unless birth_year || birthplace

      person = Person.find_by(id: record.person_id)
      return unless person

      recalculate_estimates(person, birth_year:, birthplace:)
      person.save! if person.changed?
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
      recalculate_estimates(person, birth_year: true, birthplace: true)
    end

    def recalculate_estimates(person, birth_year:, birthplace:)
      person.birth_year = person.estimated_birth_year if birth_year && person.is_birth_year_estimated?
      person.pob = CensusEstimates.birthplace(records: person.census_records) if birthplace && person.is_pob_estimated?
    end
  end
end
