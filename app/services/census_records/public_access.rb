# frozen_string_literal: true

module CensusRecords
  # Eligibility for the anonymous census representation, including signed-in
  # requests to the public API and crawlers requesting sitemap documents.
  class PublicAccess
    attr_reader :definition

    # @param definition [CensusDefinition] Schedule whose public policy applies.
    def initialize(definition)
      @definition = definition
    end

    def public?
      Setting.can_view_public?(definition.year)
    end

    def indexable?
      public? && ENV['DISALLOW_INDEXING'] != 'true'
    end

    # @return [ActiveRecord::Relation] Records readable without an account.
    def scope
      public? ? definition.model.accessible_by(ability, :read) : definition.model.none
    end

    # @param record [CensusRecord] A row from this schedule.
    def readable?(record)
      public? && ability.can?(:read, record)
    end

    # @param record [CensusRecord] A publicly readable row.
    # @return [Hash] Only explicitly associated entities with public detail pages.
    def linked_entities(record)
      entities = {}
      if Setting.can_people_public? && (person = record.person) && ability.can?(:read, person)
        entities[:person] = person.id
      end
      if (building = record.building) && ability.can?(:read, building)
        entities[:building] = building.id
      end
      entities
    end

    private

    def ability
      @ability ||= Ability.new(nil)
    end
  end
end
