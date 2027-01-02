# frozen_string_literal: true

module GlobalSearch
  # A schedule-specific proposal. Only emit comparisons the census grid
  # supports on fields exposed unconditionally on the public detail page.
  class CensusFilters
    LABELS = { pob: 'Birthplace', pob_father: 'Father’s birthplace', pob_mother: 'Mother’s birthplace',
               language_spoken: 'Language spoken', mother_tongue: 'Mother tongue',
               year_immigrated: 'Immigration year', year_naturalized: 'Naturalization year',
               birth_year: 'Birth year', age: 'Age', sex: 'Sex', occupation: 'Occupation',
               industry: 'Industry', first_name: 'First name', last_name: 'Surname', street_name: 'Street name' }.freeze
    OPERATORS = { eq: '=', lt: '<', gt: '>', cont: 'contains', in: '=' }.freeze

    attr_reader :definition, :filters, :reading

    # @return [Array<CensusFilters>] Available schedules within the visitor's filter.
    def self.options(readings, ranking)
      schedules = ranking.census_definitions
      return [] if schedules.empty?

      readings.flat_map do |reading|
        schedules.filter_map do |definition|
          next if reading.year && reading.year != definition.year

          new(definition, reading).compile
        end
      end
    end

    def type = definition.id
    def title = definition.name
    def link_label = definition.year

    def initialize(definition, reading)
      @definition = definition
      @reading = reading
      @filters = {}
    end

    # @return [CensusFilters, nil] Every clause must apply to this schedule.
    def compile
      return unless reading.clauses.all? { |clause| available?(clause.field) && add(clause) }

      self
    end

    # @return [String] Explanation for visitors before and after selecting a year.
    def label
      labels = reading.clauses.map { |clause| describe(clause) }
      labels << "Keywords “#{reading.keywords}”" if reading.keywords.present?
      labels.join(' · ')
    end

    # @param authorized_records [ActiveRecord::Relation] Schedule rows authorized for the selected locality.
    # @return [ActiveRecord::Relation] Unpaginated, independent of saved grid state.
    def records(authorized_records)
      scope = authorized_records.ransack!(filters.deep_dup).result
      return scope if reading.keywords.empty?

      scope.where(id: keyword_documents.select(:source_id))
    end

    private

    def keyword_documents
      SearchDocument.where(source_type: definition.id)
                    .where('search_vector @@ ?::tsquery', Terms.compile(reading.keywords))
    end

    def available?(field)
      return false unless LABELS.key?(field)

      options = definition.form_fields.inputs[field]
      # The grid exposes street_name in its header, and street_address
      # renders it publicly even though the form section is edit-only.
      return false unless options
      return false if options.values_at(:record_if, :if).any?

      field == :street_name || !options[:edit_only]
    end

    def add(clause)
      field, op, value = clause.deconstruct
      return school if op == :school
      return false if op == :in && !definition.model.sex_choices.include?(value)
      return false if value.is_a?(Integer) && !bound(field, op, value)

      filters["#{field}_#{op}"] = op == :in ? [value] : value.to_s
    end

    # Bound open comparisons to recorded ages or historical years. In
    # particular 998 and 999 must not pass "immigrated before 1900".
    def bound(field, operator, value)
      return false if field == :age && value > 130

      minimum, maximum = field == :age ? [0, 130] : [1000, definition.year]
      bounded_comparison(field, operator, value, minimum, maximum)
    end

    def bounded_comparison(field, operator, value, minimum, maximum)
      case operator
      when :eq then value.between?(minimum, maximum)
      when :lt
        filters["#{field}_gteq"] = minimum.to_s
        filters["#{field}_lteq"] = maximum.to_s if value > maximum
        value > minimum
      when :gt
        filters["#{field}_lteq"] = maximum.to_s
        value < maximum
      end
    end

    def school
      return filters['occupation_cont'] = 'school teacher' unless available?(:industry)

      both = { 'occupation_cont' => 'teacher', 'industry_cont' => 'school' }
      filters['g'] = { '0' => { 'm' => 'or', 'occupation_cont' => 'school teacher', 'g' => { '0' => both } } }
    end

    def describe(clause)
      field, op, value = clause.deconstruct
      if op == :school && available?(:industry)
        return 'Occupation contains “school teacher” or (occupation contains “teacher” and industry contains “school”)'
      end

      "#{LABELS.fetch(field)} #{OPERATORS.fetch(op == :school ? :cont : op)} #{value}"
    end
  end
end
