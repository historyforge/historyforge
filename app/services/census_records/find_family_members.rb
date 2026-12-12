# frozen_string_literal: true

module CensusRecords
  # Finds the other family members of this census record. Wants the same locality_id, building_id or dwelling_number,
  # same enumeration district, but allows census page before or after.
  class FindFamilyMembers
    def self.call(record:)
      new(record:).call
    end

    # Load each distinct lookup once, in one query per year and set of lookup columns.
    # Include the input rows so callers can choose their own household representative.
    def self.each_group(records)
      records.group_by(&:class).each do |model, year_records|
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

    def initialize(record:)
      @record = record
    end

    def call
      record.class.where(options).where.not(id: record.id).in_census_order
    end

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
