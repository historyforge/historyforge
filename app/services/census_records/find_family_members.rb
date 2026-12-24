# frozen_string_literal: true

module CensusRecords
  # Finds possible household peers by locality, family number, and available
  # building, dwelling, and enumeration-district fields. Callers apply
  # visibility and any census-specific household boundaries.
  class FindFamilyMembers
    # @return [Boolean] Whether the schedule marks this row as a transient rather than numbering its household.
    def self.transient_family_number?(year:, family_id:)
      year == 1940 && family_id.to_s.strip.casecmp?('T')
    end

    # @param record [CensusRecord] The source row.
    # @return [ActiveRecord::Relation] Other possible household rows in census order.
    def self.call(record:)
      new(record:).call
    end

    # Load each distinct lookup once, in one query per year and set of lookup columns.
    # @param records [Array<CensusRecord>] Input rows to group by lookup.
    # @yieldparam anchors [Array<CensusRecord>] Input rows sharing the same lookup.
    # @yieldparam rows [Array<CensusRecord>] Lookup results, including the anchors.
    # @return [void]
    def self.each_group(records)
      household_records = records.reject { |record| transient_family_number?(year: record.year, family_id: record.family_id) }
      household_records.group_by(&:class).each do |model, year_records|
        lookups = year_records.group_by { |record| new(record:).options }
        lookups.group_by { |options, _| options.keys }.each do |columns, groups|
          tuples = groups.map { |options, _| options.values }
          rows = model.where(columns => tuples).in_census_order.group_by { |row| columns.map { |column| row[column] } }
          groups.each do |options, anchors|
            yield anchors, rows.fetch(options.values, [])
          end
        end
      end
    end

    # Inverts #options. A reader with no building or dwelling constraint can
    # display a peer that has one, so the forward lookup is not symmetric.
    # @param model [Class<CensusRecord>] The Census year being searched.
    # @param attributes [Hash<String, Object>] A peer's saved household fields.
    # @return [ActiveRecord::Relation] Reviewed rows that can display that peer.
    def self.readers_of(model:, attributes:)
      return model.none if transient_family_number?(year: model.year, family_id: attributes['family_id'])

      required = attributes.slice('locality_id', 'family_id', 'enum_dist')
      model.reviewed.where(required)
        .where(building_id: [nil, attributes['building_id']].uniq)
        .where(dwelling_number: [nil, attributes['dwelling_number']].uniq)
    end

    def initialize(record:)
      @record = record
    end

    # @return [ActiveRecord::Relation] A lazy lookup that callers can constrain further.
    def call
      return record.class.none if self.class.transient_family_number?(year: record.year, family_id:)

      record.class.where(options).where.not(id: record.id).in_census_order
    end

    # @return [Hash] Lookup predicates shared by individual and batched lookups.
    #   An enumeration district may be nil in years where the column exists.
    def options
      {
        locality_id:,
        family_id:,
        **(building_id ? { building_id: } : {}),
        **(dwelling_number ? { dwelling_number: } : {}),
        **(record.enum_dist_defined? ? { enum_dist: } : {})
      }
    end

    private

    attr_reader :record

    delegate :locality_id, :family_id, :building_id, :dwelling_number, :id, to: :record

    def enum_dist
      record.enum_dist_defined? ? record.enum_dist : nil
    end
  end
end
