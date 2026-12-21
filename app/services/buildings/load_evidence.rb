# frozen_string_literal: true

module Buildings
  class LoadEvidence
    CensusObservation = Data.define(:record) do
      delegate :year, to: :record
      delegate :id, to: :record, prefix: true

      def origin_building_id = record.building_id

      def recorded_address
        return if record.street_name.blank? && record.street_house_number.blank?

        record.street_address.squish.presence
      end
    end

    def initialize(building:, user:, ability: Ability.new(user), year: nil, census_definition: nil, census_search: nil)
      @building = building
      @ability = ability
      @records = FindResidents.call(building:, year:, census_definition:, census_search:, user:, ability:)
    end

    def census_observations
      @census_observations ||= @records.map { |record| CensusObservation.new(record:) }
    end

    def census_households
      @census_households ||= FindResidents.households_by_year(@records)
    end

    def incoming_history
      @incoming_history ||= HistoryLink.readable(@building.incoming_history, :predecessor, @ability)
    end

    def outgoing_history
      @outgoing_history ||= HistoryLink.readable(@building.outgoing_history, :successor, @ability)
    end

    def primary_photo_id
      photo_scope.first&.id
    end

    def photos
      @photos ||= photo_scope.in_chronological_order.to_a
    end

    def audios
      @audios ||= @building.audios.accessible_by(@ability).in_chronological_order.to_a
    end

    def videos
      @videos ||= @building.videos.accessible_by(@ability).in_chronological_order.to_a
    end

    def narratives
      @narratives ||= @building.narratives.accessible_by(@ability).to_a
    end

    def people_by_id
      @people_by_id ||= Person.accessible_by(@ability).where(id: @records.filter_map(&:person_id)).index_by(&:id)
    end

    private

    def photo_scope
      @photo_scope ||= @building.photos.accessible_by(@ability)
    end
  end
end
