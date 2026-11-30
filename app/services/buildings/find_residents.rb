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
      @incoming_transitions ||= building.incoming_transitions.includes(:predecessor).to_a
      dated = @incoming_transitions.select(&:effective_year)
      before_cutoff, after_cutoff = dated.partition { |link| year < link.effective_year }
      sources = before_cutoff.map(&:predecessor)
      sources << building if dated.empty? || after_cutoff.any?
      sources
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
