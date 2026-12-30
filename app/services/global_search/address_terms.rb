# frozen_string_literal: true

module GlobalSearch
  # Interpret street components in context. Keep the stored transcription and
  # accept either form on the query side, including the punctuation in "St.".
  class AddressTerms
    DIRECTIONS = [%w[n north], %w[s south], %w[e east], %w[w west]].freeze
    SUFFIXES = [
      %w[aly alley], %w[ave av avenue], %w[blvd boulevard], %w[cir circle], %w[ct court],
      %w[dr drive], %w[ln lane], %w[pl place], %w[pk park], %w[pkwy parkway], %w[pt point],
      %w[rd road], %w[sq square], %w[st street], %w[terr ter terrace], %w[tr trl trail]
    ].freeze
    COMPONENTS = (DIRECTIONS + SUFFIXES).flatten.freeze

    # @param words [Array<String>] Lowercase parser tokens in input order.
    # @param terms [Array<String>] Compiled queries for individual tokens.
    def initialize(words, terms)
      @words = words
      @terms = terms.dup
      @number = words.index { |word| word.match?(/\A\d+[a-z]?\z/) }
      @start = @number ? @number + 1 : 0
      @suffix = (@start + 1...words.size).find { |i| aliases(SUFFIXES, words[i]) }
    end

    # Without an explicit direction, "319 State St" can match either side.
    # Require "319 E State" in order to exclude a resident's middle initial.
    def compile
      @terms[@suffix] = aliases(SUFFIXES, @words[@suffix]) if @suffix
      if (direction = street_direction)
        @terms[@start] = direction
        phrase = (@number || @start)..(@suffix || @start + 1)
        @terms[phrase] = ["(#{@terms[phrase].join(' <-> ')})"]
      end
      @terms.uniq.join(' & ')
    end

    private

    def street_direction
      return unless @suffix || @number
      return if (@suffix || @words.size) <= @start + 1

      aliases(DIRECTIONS, @words[@start])
    end

    def aliases(groups, word)
      group = groups.find { |variants| variants.include?(word) }
      "(#{group.join(' | ')})" if group
    end
  end
end
