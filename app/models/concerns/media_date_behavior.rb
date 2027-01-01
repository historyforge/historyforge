# frozen_string_literal: true

# The date selectors edit the stored interval. The separate date_text label
# can describe uncertainty and never determines either endpoint.
module MediaDateBehavior
  extend ActiveSupport::Concern

  included do
    enum :date_type, { year: 0, month: 1, day: 2, years: 3, months: 4, days: 5 }

    before_validation :set_dates, if: -> { @submitted_date_parts.present? }
    after_save :reset_date_parts

    scope :in_chronological_order, -> { order(arel_table[:date_start].asc.nulls_last, :id) }
  end

  # Reading a selector for display must not register an edit. A submitted
  # blank, unlike an omitted selector, explicitly clears its value.
  { date_start: '', date_end: '_end' }.each do |column, suffix|
    %i[year month day].each do |part|
      field = :"date_#{part}#{suffix}"
      define_method(field) do
        return @submitted_date_parts[field] if @submitted_date_parts&.key?(field)

        self[column]&.public_send(part)
      end

      define_method("#{field}=") do |value|
        @submitted_date_parts ||= {}
        @submitted_date_parts[field] = value
      end
    end
  end

  # Discard unsaved selector edits along with the persisted attributes.
  # @return [self]
  def reload(...)
    super.tap { reset_date_parts }
  end

  private

  def set_dates
    return unless date_type

    self.date_start = MediaDate.endpoint(date_type, date_year, date_month, date_day)
    self.date_end = MediaDate.endpoint(date_type, date_year_end, date_month_end, date_day_end, ending: true)
  end

  def reset_date_parts
    @submitted_date_parts = nil
  end
end
