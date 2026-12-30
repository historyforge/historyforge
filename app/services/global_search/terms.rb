# frozen_string_literal: true

module GlobalSearch
  # Use the same parser and dictionaries as the stored vectors. PostgreSQL
  # quotes individual lexemes, so visitor punctuation cannot add operators.
  module Terms
    MAX_LENGTH = 200
    MAX_TERMS = 12

    class Invalid < ArgumentError; end

    # @return [String] A tsquery requiring each term in one document.
    # @raise [Invalid] for missing text or excessive input.
    def self.compile(text)
      unless text.is_a?(String) && text.length <= MAX_LENGTH && !text.include?("\0")
        raise Invalid, "Expected up to #{MAX_LENGTH} characters of search text"
      end

      words = tokenize(text)
      raise Invalid, 'Enter a word or number' if words.empty?
      raise Invalid, "Enter at most #{MAX_TERMS} terms" if words.length > MAX_TERMS

      words.map { |exact, stem| term(exact, stem) }.uniq.join(' & ')
    end

    def self.tokenize(text)
      ApplicationRecord.connection.exec_query(<<~SQL, 'Tokenize public search', [text]).rows
        SELECT array_to_tsvector(ts_lexize('simple', token))::text AS exact,
               array_to_tsvector(lexemes)::text AS stem
        FROM ts_debug('english', $1) WHERE dictionary IS NOT NULL
      SQL
    end
    private_class_method :tokenize

    # A and C use simple, B and D use English. Stop words such as "Will"
    # still matter in names. Equal forms need just one unweighted lookup.
    def self.term(exact, stem)
      return exact if exact == stem
      return "#{exact}:AC" if stem.empty?

      "(#{exact}:AC | #{stem}:BD)"
    end
    private_class_method :term
  end
end
