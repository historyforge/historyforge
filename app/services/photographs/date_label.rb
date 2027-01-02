# frozen_string_literal: true

module Photographs
  # A transcription describes its stated period, even when uncertain. Never
  # widen circa dates or turn an open bound into a finite interval.
  class DateLabel
    Period = Data.define(:date_type, :date_start, :date_end, :approximate)
    QUALIFIER = /\A(?:ca\.|est\.)\s*/i
    MONTHS = Date::MONTHNAMES.zip(0..12).to_h.merge(Date::ABBR_MONTHNAMES.zip(0..12).to_h, 'Sept' => 9).except(nil)

    # @return [Period, nil] nil for unsupported, incomplete or impossible dates.
    def self.parse(text)
      label = text.strip
      value = label.delete_suffix('?').strip.sub(QUALIFIER, '')
      new(value, value != label).period
    end

    def initialize(value, approximate)
      @value = value
      @approximate = approximate
    end

    def period
      case @value
      when /\A(\d{4})\z/
        single('year', Regexp.last_match(1))
      when /\A(\d{4})-(\d{2})-(\d{2})\z/
        single('day', *Regexp.last_match.captures)
      when /\A([a-z]+)\.?(?: (\d{1,2}),)? (\d{4})\z/i
        named_month(*Regexp.last_match.captures)
      else
        years
      end
    end

    private

    def named_month(month, day, year)
      single(day ? 'day' : 'month', year, MONTHS[month.capitalize], day)
    end

    def years
      case @value
      when /\A(\d{3}0)s\z/i
        year = Regexp.last_match(1).to_i
        range(year, year + 9)
      when /\A(\d{4})\s*[-–]\s*((?:ca\.\s*)?\d{4})\z/i
        first, last = Regexp.last_match.captures
        range(first.to_i, last.sub(QUALIFIER, '').to_i) unless last.match?(QUALIFIER) && !@approximate
      end
    end

    def single(type, year, month = nil, day = nil)
      return unless year.to_i.between?(1800, Date.current.year)

      date = MediaDate.endpoint(type, year, month, day)
      Period.new(type, date, nil, @approximate) if date
    rescue Date::Error
      nil
    end

    def range(first, last)
      return unless first >= 1800 && last.between?(first, Date.current.year)

      start = MediaDate.endpoint('years', first, nil, nil)
      finish = MediaDate.endpoint('years', last, nil, nil, ending: true)
      Period.new('years', start, finish, @approximate)
    end
  end
end
