# frozen_string_literal: true

module Buildings
  # Saves the units that combined into this building and their recorded years.
  class SaveCombination
    def initialize(building, combinations)
      @building = building
      @combinations = combinations
    end

    def call
      years = member_years
      units = Building.where(id: years.keys).index_by(&:id)
      if units.size != years.size || units.values.any? { |unit| unit.id == @building.id || unit.locality_id != @building.locality_id }
        invalid!('Select different buildings in the same locality for the combination.')
      end
      if units.values.any? { |unit| unit.combined_into_id && unit.combined_into_id != @building.id }
        invalid!('An earlier dwelling is already linked to another combined building.')
      end

      if @building.persisted?
        @building.combined_from.where.not(id: years.keys).find_each do |unit|
          unit.update!(combined_into: nil, combined_year: nil)
        end
      end
      yield
      units.each do |id, unit|
        unit.assign_attributes(combined_into: @building, combined_year: years.fetch(id))
        unit.save! if unit.changed?
      end
      @building.association(:combined_from).reset
    end

    private

    def member_years
      @combinations.each_with_object({}) do |combination, years|
        ids = Array(combination[:building_ids]).compact_blank
        next if ids.empty?

        year = combination[:year].presence
        if year
          year = Integer(year.to_s, 10, exception: false)
          invalid!('The combination year must be a whole number.') unless year
          invalid!('The combination year is out of range.') unless Building.type_for_attribute('combined_year').serializable?(year)
        end
        ids.each do |value|
          id = Integer(value.to_s, 10, exception: false)
          invalid!('Select valid earlier buildings.') unless id
          invalid!('Select each earlier dwelling only once for a combination.') if years.key?(id)
          years[id] = year
        end
      end
    end

    def invalid!(message)
      @building.errors.add(:base, message)
      raise ActiveRecord::RecordInvalid, @building
    end
  end
end
