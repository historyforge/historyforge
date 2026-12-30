# frozen_string_literal: true

module GlobalSearch
  # The public date is a transcription, often approximate or a range.
  # “In” looks for a year as written. Inequalities require a plain year.
  class PhotographPhrases
    def initialize(text)
      @text = text
    end

    # @return [Phrases::Reading, nil] Explicit caption, description or date
    #   criteria with any remaining words confined to the same photograph.
    def call
      return if @text.match?(/\b(?:or|not|except|without)\b/i)

      clauses = [date, text_field].compact
      return if clauses.empty? && !@text.match?(/\Aof [[:alnum:]]/i)

      Phrases::Reading.new('filters', clauses, @text.sub(/\Aof /i, ''), nil)
    end

    private

    def date
      match = /\b(taken |dated )?(in |from |before |after )?([1-9]\d{3})\z/i.match(@text)
      return unless match && (match[1] || match[2] || match.begin(0).zero?)

      @text = match.pre_match.strip
      operator = { 'before ' => :lt, 'after ' => :gt }.fetch(match[2].to_s.downcase, :eq)
      Phrases::Clause.new(:date_text, operator, match[3])
    end

    def text_field
      match = /\A(?:with )?(caption|description) (.+)\z/i.match(@text)
      return unless match

      @text = ''
      Phrases::Clause.new(match[1].downcase.to_sym, :cont, match[2])
    end
  end
end
