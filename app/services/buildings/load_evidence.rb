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

    # @param resident_loader [Class<FindResidents>] The HTML page requests read-only display
    #   fields. Forge, API and editor consumers retain complete census records.
    def initialize(building:, user:, ability: Ability.new(user), year: nil, census_definition: nil, census_search: nil,
                   resident_loader: FindResidents)
      @building = building
      @ability = ability
      # Only the detail lookup projects these flags. API and Forge records
      # have no link information and always use the scoped association loaders.
      if building.has_attribute?(:linked_audios)
        @audios = [] unless building.linked_audios
        @videos = [] unless building.linked_videos
        @narratives = [] unless building.linked_narratives
      end
      @history = LoadHistory.new(building:, ability:)
      @records = resident_loader.call(building:, year:, census_definition:, census_search:, user:, ability:)
    end

    def census_observations
      @census_observations ||= @records.map { |record| CensusObservation.new(record:) }
    end

    def census_households
      @census_households ||= FindResidents.households_by_year(@records)
    end

    def incoming_history = @history.incoming

    def outgoing_history = @history.outgoing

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

    # @return [Set<Integer>] IDs authorized for household links and API URLs.
    def readable_person_ids
      @readable_person_ids ||= Person.accessible_by(@ability).where(id: @records.filter_map(&:person_id)).pluck(:id).to_set
    end

    private

    def photo_scope
      @photo_scope ||= @building.photos.accessible_by(@ability)
    end
  end
end
