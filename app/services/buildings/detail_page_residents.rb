# frozen_string_literal: true

module Buildings
  # Read-only Census rows for the Building HTML page, including its summary and JSON-LD.
  class DetailPageResidents < FindResidents
    COLUMNS = %i[
      id building_id person_id locality_id ward family_id dwelling_number
      name_prefix first_name middle_name last_name name_suffix sex age occupation
      street_house_number street_prefix street_name street_suffix apartment_number
    ].freeze

    # @return [Array<CensusRecord>] Authorized rows in schedule and sheet order.
    #   Splits and combinations can change the source building for each year.
    def call
      return super if @user || year || @census_definition || @census_search || @visible_years.size < 2
      return super if building.parent_id || building.combined_from.to_a.any?
      return [] unless @ability.can?(:read, building)

      branches = @visible_years.map { |yr| branch(CensusYears.class_for(yr)) }
      sql = "SELECT year, payload FROM (#{branches.join(' UNION ALL ')}) residents ORDER BY year, position"
      bind = ActiveRecord::Relation::QueryAttribute.new('building_id', building.id, Building.type_for_attribute('id'))
      Building.with_connection do |connection|
        result = connection.select_all(sql, 'Building Census residents', [bind], preparable: true)
        result.rows.map do |yr, payload|
          attributes = JSON.parse(payload)
          attributes.delete('position')
          CensusYears::YEAR_CLASSES.fetch(yr).instantiate(attributes).tap(&:readonly!)
        end
      end
    end

    private

    # Keep each schedule's types in the JSON payload. UNION ALL alone does
    # not guarantee order, so carry the schedule's row number through the union.
    def branch(model)
      order = model.in_census_order.order(:id).order_values.map(&:to_sql).join(', ')
      position = Arel.sql("row_number() OVER (ORDER BY #{order}) AS position")
      rows = model.accessible_by(@ability).where('building_id = $1').select(*columns_for(model), position)
      "SELECT #{model.year} AS year, r.position, row_to_json(r)::text AS payload FROM (#{rows.to_sql}) r"
    end

    def load_records(records)
      records.select(*columns_for(records.klass)).readonly.to_a
    end

    # Household grouping uses enumeration districts when the schedule has them.
    # The resident table displays relationship to head beginning in 1880.
    def columns_for(model)
      columns = COLUMNS.dup
      columns << :enum_dist if model.column_names.include?('enum_dist')
      columns << :relation_to_head if model.year >= 1880
      columns
    end
  end
end
