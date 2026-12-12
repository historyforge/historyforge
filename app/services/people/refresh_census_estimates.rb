# frozen_string_literal: true

module People
  class RefreshCensusEstimates
    def self.call(record:, connection_changed: false)
      new(record).call(connection_changed:)
    end

    def initialize(record)
      @record = record
    end

    def call(connection_changed:)
      if connection_changed
        refresh_connection
      elsif record.person_id
        refresh_birth_year
      end
    end

    private

    attr_reader :record

    def refresh_connection
      from_id, to_id = record.saved_change_to_person_id
      # A merge can delete the previous Person before the census change commits.
      person_from = Person.find_by(id: from_id) if from_id
      person_to = Person.find_by(id: to_id) if to_id

      if person_to
        refresh_person(person_to)
        CensusRecords::AuditPersonConnection.call(person: person_to, record:, connected: true)
      end

      if person_from
        CensusRecords::AuditPersonConnection.call(person: person_from, record:, connected: false)
        refresh_person(person_from)
      end
    end

    def refresh_person(person)
      person.is_birth_year_estimated ||= !person.birth_year
      person.is_pob_estimated ||= !person.pob
      person.birth_year = person.estimated_birth_year if person.is_birth_year_estimated?
      person.pob = EstimateBirthplace.call(records: person.census_records) if person.is_pob_estimated?
      person.save
    end

    def refresh_birth_year
      person = Person.find_by(id: record.person_id)
      return unless person&.is_birth_year_estimated?

      person.birth_year = person.estimated_birth_year
      person.save if person.will_save_change_to_birth_year?
    end
  end
end
