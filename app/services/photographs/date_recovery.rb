# frozen_string_literal: true

module Photographs
  # Review conflicting evidence before trusting even a well-formed label.
  class DateRecovery
    ASSESSMENT = /tax assessment photograph\b.*?\btaken (?:in|between) (.+?) for the purposes of government appraisal/im

    def initialize(photo, history)
      @photo = photo
      @label = photo.date_text.to_s.strip
      @history = history
      @caption_date = photo.caption.to_s[ASSESSMENT, 1]
    end

    # @return [Hash] Decision and supporting evidence. Only :candidate can be applied.
    def decision
      return existing if @photo.date_start || @photo.date_end
      return review('Previous label removed') if @label.empty? && @history[:previous_label]

      period = DateLabel.parse(@label)
      return assess(period) if period

      unresolved
    end

    private

    def unresolved
      return recover_assessment if @caption_date == '1954' && ['', '9154', '1054'].include?(@label)
      return review('Previous date removed') if @history[:previous_dates]
      return { status: :undated } if @caption_date.nil? && ['', 'Undated'].include?(@label)

      review('Unrecognized, invalid or open-ended date')
    end

    def existing
      return { status: :existing } if @photo.date_start && (!range? || @photo.date_end)

      review('Incomplete interval')
    end

    def range?
      %w[years months days].include?(@photo.date_type)
    end

    def review(reason)
      @history.merge(status: :review, reason:, caption_date: @caption_date)
    end

    # Two transcription errors in the 1954 tax assessment collection.
    # Require independent evidence on the same record, never a local ID.
    def recover_assessment
      assess(DateLabel.parse(@caption_date), source: :assessment_caption)
    end

    def assess(period, source: :date_text)
      return review('Conflicting PaperTrail date') if history_conflict?(period)
      return review('Check assessment caption') if @caption_date && !compatible_caption?(period)

      { status: :candidate, source:, **period.to_h }
    end

    def history_conflict?(period)
      prior = @history[:previous_dates]
      return false unless prior

      prior['date_start'].to_s != period.date_start.to_s || prior['date_end'].to_s != period.date_end.to_s ||
        prior['date_type'] != Photograph.date_types.fetch(period.date_type).to_s
    end

    def compatible_caption?(period)
      caption = DateLabel.parse(@caption_date.sub(/\Athe /i, ''))
      return false unless caption
      return false if caption.approximate && !period.approximate

      return false unless caption.date_end == period.date_end

      same_start?(caption, period)
    end

    def same_start?(caption, period)
      if [caption.date_type, period.date_type].include?('year')
        caption.date_start.year == period.date_start.year
      else
        caption.date_start == period.date_start
      end
    end
  end
end
