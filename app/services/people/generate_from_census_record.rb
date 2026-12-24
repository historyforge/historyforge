# frozen_string_literal: true

module People
  class GenerateFromCensusRecord
    Result = Data.define(:status, :person)

    # @param record [CensusRecord] A persisted census row whose link is checked under lock.
    # @return [Result] :created with the new person, :already_linked without a person,
    #   or :invalid with the unsaved person and its validation errors.
    def self.call(record:)
      new(record:).call
    end

    def call
      record.with_lock do
        next Result.new(status: :already_linked, person: nil) if record.person_id

        person = person_from_census_record
        unless person.save(context: :census_generation)
          # Building the association sets the inverse on the census row.
          record.association(:person).reset
          Rails.logger.warn(
            "Person generation failed for census #{record.census_definition.id} row #{record.id}. " \
            "Invalid fields: #{person.errors.attribute_names.join(', ')}"
          )
          next Result.new(status: :invalid, person:)
        end

        # The has_many association saves the link with the new person. A
        # second census save would clear the link change before after_commit.
        unless record.class.exists?(id: record.id, person_id: person.id)
          raise ActiveRecord::RecordNotSaved.new("Could not link census row #{record.id} to a person", record)
        end

        Result.new(status: :created, person:)
      end
    end

    private

    attr_reader :record

    def initialize(record:)
      @record = record
    end

    def person_from_census_record
      # Create person without associations first to avoid premature callbacks
      person = Person.new

      # Set all attributes before adding associations
      person.first_name = record.first_name
      person.middle_name = record.middle_name
      person.last_name = record.last_name
      person.name_prefix = record.name_prefix
      person.name_suffix = record.name_suffix
      person.race = record.race
      person.sex = record.sex
      person.birth_year = record.implied_birth_year
      person.pob = record.pob

      # Add the census record association after attributes are set
      person.send("census#{record.year}_records") << record

      # Add locality and name after all core attributes are set
      person.add_locality_from(record)
      person.add_name_from(record)

      person
    end
  end
end
