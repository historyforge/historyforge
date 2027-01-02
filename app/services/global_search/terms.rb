# frozen_string_literal: true

module GlobalSearch
  # Use the same parser and dictionaries as the stored vectors. PostgreSQL
  # quotes individual lexemes, so visitor punctuation cannot add operators.
  class Terms
    MAX_LENGTH = 200
    MAX_TERMS = 12

    class Invalid < ArgumentError; end

    # @return [Array<String>] Original tokens in parser order, lowercased.
    attr_reader :tokens

    # @return [String] A tsquery requiring each term in one document.
    # @raise [Invalid] for missing text or excessive input.
    def self.compile(text)
      new(text).query
    end

    def initialize(text)
      validate_text(text)

      words = tokenize(text)
      raise Invalid, 'Enter a word or number' if words.empty?
      raise Invalid, "Enter at most #{MAX_TERMS} terms" if words.length > MAX_TERMS

      @tokens = words.map(&:last)
      @terms = words.map { |exact, stem, _| term(exact, stem) }
    end

    # @return [String] Compiled query for the original input.
    def query
      AddressTerms.new(tokens, @terms).compile
    end

    # @return [String] Probe with ? for the edited word. A correction can
    #   itself be a street component, changing aliases and phrase boundaries.
    def spelling_pattern(index, word = '?')
      words = tokens.dup
      words[index] = word
      terms = @terms.dup
      terms[index] = '?'
      AddressTerms.new(words, terms).compile
    end

    private

    def validate_text(text)
      return if text.is_a?(String) && text.length <= MAX_LENGTH && !text.include?("\0")

      raise Invalid, "Expected up to #{MAX_LENGTH} characters of search text"
    end

    def tokenize(text)
      ApplicationRecord.connection.exec_query(<<~SQL, 'Tokenize public search', [text]).rows
        SELECT array_to_tsvector(ts_lexize('simple', token))::text AS exact,
               array_to_tsvector(lexemes)::text AS stem, lower(token)
        FROM ts_debug('english', $1) WHERE dictionary IS NOT NULL
      SQL
    end

    # A and C use simple, B and D use English. Stop words such as "Will"
    # still matter in names. Equal forms need just one unweighted lookup.
    def term(exact, stem)
      return exact if exact == stem
      return "#{exact}:AC" if stem.empty?

      "(#{exact}:AC | #{stem}:BD)"
    end
  end
end
