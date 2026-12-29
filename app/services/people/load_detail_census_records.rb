# frozen_string_literal: true

module People
  # Loads all federal Census appearances for one HTML detail page in one round trip.
  # Visibility is applied by LoadCensusEvidence before rendering the evidence.
  module LoadDetailCensusRecords
    COLUMNS = %w[
      id person_id locality_id building_id created_by_id reviewed_at family_id dwelling_number ward page_number page_side
      name_prefix first_name middle_name last_name name_suffix sex age occupation attended_school race pob
      street_house_number street_prefix street_name street_suffix apartment_number city state
    ].freeze
    SCHEDULE_COLUMNS = %w[enum_dist age_months birth_month industry marital_status relation_to_head].freeze

    class << self
      # @param person [Person] The persisted person authorized by the controller.
      # @return [Array<CensusRecord>] Unfiltered, read-only appearances in year and record ID order.
      def call(person:)
        bind = ActiveRecord::Relation::QueryAttribute.new('person_id', person.id, Person.type_for_attribute('id'))
        Person.with_connection do |connection|
          # Let PostgreSQL reuse the ten-year plan across people on this connection.
          result = connection.select_all(sql, 'Person Census appearances', [bind], preparable: true)
          result.rows.map do |year, payload|
            record = CensusYears::YEAR_CLASSES.fetch(year).instantiate(JSON.parse(payload))
            record.association(:person).target = person
            record.readonly!
            record
          end
        end
      end

      private

      # JSON preserves schedule-specific fields and types (e.g. months of school in
      # 1900 versus a boolean elsewhere). Only the person ID varies between requests.
      def sql
        @sql ||= begin
          branches = CensusYears::YEAR_CLASSES.map do |year, model|
            columns = COLUMNS + (SCHEDULE_COLUMNS & model.column_names)
            rows = model.select(*columns).where('person_id = $1')
            "SELECT #{year} AS year, c.id, row_to_json(c)::text AS payload FROM (#{rows.to_sql}) c"
          end
          "SELECT year, payload FROM (#{branches.join(' UNION ALL ')}) appearances ORDER BY year, id".freeze
        end
      end
    end
  end
end
