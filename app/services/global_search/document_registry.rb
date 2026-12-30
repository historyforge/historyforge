# frozen_string_literal: true

module GlobalSearch
  # Resolve permanent source keys without treating stored values as class names.
  # CensusRegistry owns schedule uniqueness and the projection requires an
  # explicit field selection even for a registered schedule.
  module DocumentRegistry
    # Schedules opt into search by declaring their historical fields. A
    # registered census pack can support transcription before public search.
    # @return [Array<String>] Approved source types, including disabled schedules.
    def self.source_types
      Documents::Census::WORK_FIELDS.keys
    end

    # @param source_type [String] Permanent census identifier, independent of year visibility.
    # @return [Documents::Census] Projection for this source.
    # @raise [KeyError] if the source is unknown or has no approved projection
    def self.fetch(source_type)
      definition = CensusRegistry.find(source_type) if source_type.is_a?(String)
      raise KeyError, "Unknown search document source: #{source_type.inspect}" unless definition

      Documents::Census.new(definition)
    end
  end
end
