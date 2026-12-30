# frozen_string_literal: true

module GlobalSearch
  # Resolve permanent source keys without treating stored values as class names.
  module DocumentRegistry
    PROJECTIONS = {
      'person' => Documents::Person,
      'person_name' => Documents::PersonName,
      'building' => Documents::Building,
      'address' => Documents::Address
    }.freeze
    TYPES = (Documents::Census::WORK_FIELDS.keys + PROJECTIONS.keys).freeze
    raise ArgumentError, 'Duplicate search document source' unless TYPES.uniq == TYPES

    # @return [Array<String>] Approved source types, including disabled schedules.
    def self.source_types
      TYPES
    end

    # @return [String, nil] Permanent key, or nil for a registered census
    #   pack that supports transcription before opting into public search.
    def self.source_for(record)
      case record
      when Person then 'person'
      when PersonName then 'person_name'
      when Building then 'building'
      when Address then 'address'
      when CensusRecord
        type = record.census_definition.id
        type if Documents::Census::WORK_FIELDS.key?(type)
      else raise ArgumentError, "Unknown search source model: #{record.class}"
      end
    end

    # @param source_type [String] Permanent source key.
    # @return [Documents::Projection] Projection for this source.
    # @raise [KeyError] if the source is unknown or has no approved projection
    def self.fetch(source_type)
      return PROJECTIONS.fetch(source_type).new if PROJECTIONS.key?(source_type)

      definition = CensusRegistry.find(source_type) if source_type.is_a?(String)
      raise KeyError, "Unknown search document source: #{source_type.inspect}" unless definition

      Documents::Census.new(definition)
    end
  end
end
