# frozen_string_literal: true

# Convert media form selections into inclusive calendar boundaries.
module MediaDate
  PRECISION = { 'year' => 1, 'years' => 1, 'month' => 2, 'months' => 2, 'day' => 3, 'days' => 3 }.freeze

  # @param type [String] Precision and range from MediaDateBehavior#date_type.
  # @param ending [Boolean] Use the last day of the selected period.
  # @return [Date, nil] An incomplete selection has no date. A single
  #   date never retains the end of a previously entered range.
  def self.endpoint(type, year, month, day, ending: false)
    return if ending && %w[year month day].include?(type)

    parts = [year, month, day].take(PRECISION.fetch(type))
    return if parts.any?(&:blank?)

    date = Date.new(*parts.map { |part| Integer(part.to_s, 10) })
    ending ? last_day(date, type) : date
  end

  def self.last_day(date, type)
    case type
    when 'years' then date.end_of_year
    when 'months' then date.end_of_month
    when 'days' then date
    end
  end
  private_class_method :last_day
end
