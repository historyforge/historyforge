# frozen_string_literal: true

module Buildings
  # Loads the residents of a building record.
  class FindResidents
    # @return [Array<CensusRecord>] Readable records in census order, including eligible
    #   predecessors. The default loader returns complete records.
    def self.call(**)
      new(**).call
    end

    # @param records [Array<CensusRecord>] Readable residents in census order.
    # @return [Hash<Integer, Array<Array<CensusRecord>>>] Households separated by their original dwelling and census scope.
    def self.households_by_year(records)
      records.group_by(&:year).transform_values do |rows|
        rows.group_by(&:building_id).values.flat_map do |origin_rows|
          origin_rows.group_by { |row| household_key(row) }.values
        end
      end
    end

    def initialize(building:, year: nil, census_definition: nil, census_search: nil, user: nil, ability: Ability.new(user))
      @building = building
      @year = year.presence&.to_i
      @census_definition = census_definition
      @census_search = census_search
      @ability = ability
      @user = user
      @visible_years = CensusYears.visible_to_user(user)
    end

    def call
      if @census_definition
        selected_year = @census_definition.year
        return [] unless Setting.can_view_public?(selected_year) || (@user && Setting.can_view_private?(selected_year))

        return load_for_year(@census_definition.year, @census_definition.model)
      end

      years = year ? @visible_years & [year] : @visible_years
      years.flat_map { |visible_year| load_for_year(visible_year) }
    end

    def self.household_key(row)
      family_id = row.family_id
      return row if family_id.blank? || CensusRecords::FindFamilyMembers.transient_family_number?(year: row.year, family_id:)

      district = row.enum_dist if row.enum_dist_defined?
      [row.locality_id, row.ward, district, row.dwelling_number, family_id]
    end
    private_class_method :household_key

    private

    attr_reader :building, :year

    def load_for_year(year, record_class = CensusYears.class_for(year))
      ids = sources_for_year(year).filter_map { |source| source.id if @ability.can?(:read, source) }
      return [] if ids.empty?

      records = record_class.accessible_by(@ability).where(building_id: ids)
      if @census_search
        return [] unless @census_search.entity_class == record_class

        selection = @census_search.scoped.except(:order, :includes).select(:id)
        records = records.where(id: selection)
      end
      load_records(records.in_census_order.order(:id)).uniq(&:id)
    end

    # @param records [ActiveRecord::Relation] Authorized, filtered and ordered rows for one schedule.
    def load_records(records)
      records.to_a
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
  end
end
