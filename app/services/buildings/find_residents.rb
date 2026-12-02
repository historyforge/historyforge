# frozen_string_literal: true

module Buildings
  # Loads the residents of a building record.
  class FindResidents
    def self.call(building:, year: nil, filters: nil, user: nil)
      new(building:, year:, filters:, user:).call
    end

    def initialize(building:, year: nil, filters: nil, user: nil)
      @building = building
      @year = year.presence&.to_i
      @filters = filters
      @ability = Ability.new(user)
      @visible_years = CensusYears.visible_to_user(user)
    end

    def call
      prepare_filters(@filters)

      years = year ? @visible_years & [year] : @visible_years
      years.flat_map { |visible_year| load_for_year(visible_year) }
    end

    private

    attr_reader :building, :year

    def load_for_year(year)
      ids = sources_for_year(year).filter_map { |source| source.id if @ability.can?(:read, source) }
      return [] if ids.empty?

      records = CensusYears.class_for(year).accessible_by(@ability).where(building_id: ids)
      records = records.ransack(@filters).result if @filters
      records.in_census_order.to_a.uniq(&:id)
    end

    def sources_for_year(year)
      @parent, @split_year, @units = building.parent, building.hive_year, building.combined_from.to_a unless defined?(@units)
      split_cutoff = @split_year if @parent
      before_split = split_cutoff && year < split_cutoff
      earlier = before_split ? [@parent] : []

      pending_units = @units.select { |unit| unit.combined_year && year < unit.combined_year }
      earlier.concat(pending_units.reject { |unit| unit.parent_id && unit.hive_year && year < unit.hive_year })
      finished_combination = @units.any? { |unit| unit.combined_year && year >= unit.combined_year }
      dated_combination = @units.any?(&:combined_year)
      returning_unit = pending_units.any? { |unit| unit.parent_id == building.id }
      own_census = split_cutoff ? !before_split : !dated_combination
      earlier << building if own_census || finished_combination || returning_unit
      earlier
    end

    def prepare_filters(filters)
      return if filters.blank?

      @filters = filters.is_a?(String) ? JSON.parse(filters) : filters
      @filters = @filters.each_with_object({}) do |item, hash|
        hash[item[0].to_sym] = item[1] if item[1].present?
      end
    end
  end
end
