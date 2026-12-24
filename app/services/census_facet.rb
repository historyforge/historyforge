# frozen_string_literal: true

class CensusFacet
  UNKNOWN_VALUES = %w[unknown un unk].freeze
  CALENDAR_FIELDS = %i[birth_month marriage_month].freeze

  def initialize(search, facet)
    @search = search
    @facet = facet.to_s.to_sym
    raise ArgumentError, 'Unsupported census summary field' unless search.summary_fields.include?(@facet)
  end

  # @return [Hash] Display rows and coverage information, including whether
  #   the form presents this question only for applicable census respondents.
  def calculate(counts = recorded_counts(@search.scoped))
    totals = Hash.new(0)
    rows = []
    counts.each do |stored_value, count|
      value = effective_value(stored_value)
      status, label = classify(value)
      if status == 'value'
        rows << [value, label, count]
      else
        totals[status] += count
      end
    end

    chart_rows = chart_rows_for(rows)
    included = chart_rows.sum(&:last)
    blank = totals['blank']
    unknown = totals['unknown']
    outside_range = totals['outside_range']
    matching = included + blank + unknown + outside_range
    {
      rows: chart_rows, included:, matching:, blank:, unknown:,
      outside_range:,
      chart: buckets || calendar_months? || school_months? ? :bar : :pie,
      explanation: options[:demographics_explanation],
      description: field_description,
      conditional: school_months? || options[:depends_on].present? || options[:record_if].present?
    }
  end

  def columns
    @columns ||= if age_with_months?
      %i[age age_months]
    elsif age_with_birth_month?
      %i[age birth_month]
    else
      [@facet]
    end
  end

  def classify_stored_value(stored_value)
    classify(effective_value(stored_value))
  end

  def matching_records(relation, selector)
    status, separator, label = selector.to_s.partition(':')
    if status == 'value'
      return relation.none if separator.empty?
    elsif separator.present? || !%w[blank unknown outside_range].include?(status)
      return relation.none
    end

    values = recorded_counts(relation).keys.select do |stored_value|
      row_status, row_label = classify(effective_value(stored_value))
      row_status == status && (status != 'value' || row_label.to_s == label)
    end
    return relation.none if values.empty?

    columns.one? ? relation.where(@facet => values) : relation.where(columns => values)
  end

  private

  def recorded_counts(relation)
    scope = relation.except(:order, :limit, :offset, :includes)
    scope.group(*columns).count
  end

  def age_with_months?
    @facet == :age && @search.entity_class.column_names.include?('age_months')
  end

  def age_with_birth_month?
    @facet == :age && @search.entity_class.column_names.include?('birth_month') &&
      @search.entity_class.census_definition.age_decoder == :zero_is_under_one
  end

  def effective_value(stored_value)
    return stored_value if columns.one?

    years, months = stored_value
    if columns.last == :birth_month
      # The 1950 transcription records an infant's birth month in place of age.
      return 0 if years.nil? && (1..12).cover?(months)

      return years
    end
    return 1 if months == 12 && (years.nil? || years.zero?)
    return 0 if years.nil? && (0..11).cover?(months)
    return 999 if years.nil? && months == 999

    years
  end

  def classify(value)
    return ['blank'] if blank?(value)
    return ['unknown'] if unknown?(value)

    label = row_label(value)
    return ['outside_range'] if label.nil? && (calendar_months? || school_months? || buckets)

    ['value', label]
  end

  def blank?(value)
    return true if value.nil?
    return false unless value.is_a?(String)

    text = value.strip
    text.empty? || (@facet == :relation_to_head && text.casecmp?('blank'))
  end

  def row_label(value)
    if calendar_months?
      Date::MONTHNAMES.fetch(value) if (1..12).cover?(value)
    elsif school_months?
      value if (0..12).cover?(value)
    elsif buckets
      from, to, step = buckets
      return unless value >= from && value < to + step
      return 'Under 1 year' if @facet == :age && value.zero?

      bucket_label(from + (value - from).div(step) * step, step)
    else
      label_for(value)
    end
  end

  def chart_rows_for(rows)
    labels = fixed_labels
    return categorical_rows(rows) unless labels

    counts = Hash.new(0)
    rows.each { |_, label, count| counts[label] += count }
    labels.map { |label| [label, counts[label]] }
  end

  def fixed_labels
    return Date::MONTHNAMES.drop(1) if calendar_months?
    return (0..12).to_a if school_months?
    return unless buckets

    from, to, step = buckets
    labels = from.step(to, step).map { |start| bucket_label(start, step) }
    labels.unshift('Under 1 year') if @facet == :age
    labels
  end

  def bucket_label(start, step)
    first = @facet == :age && start.zero? ? 1 : start
    "#{first} - #{start + step - 1}"
  end

  def options
    @options ||= @search.form_fields_config.options_for(@facet)
  end

  def field_description
    I18n.t("#{@search.entity_class.year}.#{@facet}", scope: :census_summary_fields,
           default: [:"defaults.#{@facet}", '']).presence
  end

  def unknown?(value)
    CensusRecords::UnknownCodes.unknown?(@facet, value) || UNKNOWN_VALUES.include?(value.to_s.strip.downcase)
  end

  def calendar_months?
    CALENDAR_FIELDS.include?(@facet)
  end

  def school_months?
    @facet == :attended_school && @search.entity_class.year == 1900
  end

  def categorical_rows(rows)
    ranks = choice_ranks
    ordered = rows.map do |value, label, count|
      sort_value = income_amount? ? value : label
      key = [ranks.fetch(value.to_s.downcase, ranks.size), natural_order(sort_value)]
      [key, label, count]
    end.sort_by(&:first)
    ordered.each_with_object(Hash.new(0)) do |(_, label, count), labels|
      labels[label] += count
    end.to_a
  end

  def label_for(value)
    case options[:as]
    when :boolean then value ? 'Yes' : 'No'
    when :radio_buttons, :radio_buttons_other
      attribute = options[:coded].is_a?(Symbol) ? options[:coded] : @facet
      Translator.option(attribute, value.to_s)
    else value
    end
  end

  def choice_ranks
    return { 'true' => 0, 'false' => 1 } if options[:as] == :boolean
    return {} if income_amount?

    Array(options[:collection]).map { |choice| Array(choice).last.to_s.downcase }.each_with_index.to_h
  end

  def income_amount?
    @search.entity_class.income_amount_fields.include?(@facet)
  end

  def natural_order(value)
    return [[0, value]] if value.is_a?(Numeric)

    value.to_s.downcase.scan(/\d+|\D+/).map { |part| part.match?(/\A\d/) ? [0, part.to_i] : [1, part] }
  end

  def buckets
    return unless options[:as] == :integer
    return [0, 135, 5] if @facet == :age
    return [1800, 2000, 10] if @facet == :year_immigrated || @facet.to_s.match?(/(?:\A|_)year(?:_|\z)/)

    nil
  end
end
