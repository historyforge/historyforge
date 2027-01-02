# frozen_string_literal: true

module GlobalSearch
  # Recognize a small grammar in visitor text. Values are never field names.
  # An ambiguous adjective produces alternatives, never an inferred nationality.
  class Phrases
    Clause = Data.define(:field, :operator, :value)
    Reading = Data.define(:key, :clauses, :keywords, :year)
    YEARS = { 'died' => :death_year, 'built' => :year_earliest, 'demolished' => :year_latest,
              'immigrated' => :year_immigrated, 'naturalized' => :year_naturalized, 'born' => :birth_year }.freeze
    COMPARISONS = { 'before' => :lt, 'under' => :lt, 'after' => :gt, 'over' => :gt, 'in' => :eq }.freeze
    TEXT = { 'occupation' => :occupation, 'industry' => :industry, 'surname' => :last_name,
             'street' => :street_name, 'forename' => :first_name, 'named' => :name }.freeze

    def initialize(text)
      @words = text.squish.split(/[ ,]+/).compact_blank
      @keywords = []
      @clauses = []
    end

    # @return [Array<Reading>] Explicit criteria and any words still required
    #   on the same row. Decline unsupported logic instead of guessing.
    def call
      return [] unless supported?

      until @words.empty?
        connector = conjunction? ? @words.shift : nil
        return [] unless consume(@words.map(&:downcase), connector)
      end
      readings
    end

    private

    def supported?
      return false if @words.map(&:downcase).intersect?(%w[or not except without])

      @words.all? { |word| word.match?(/\A[[:alnum:]][[:alnum:]'’.-]*\z/) }
    end

    def consume(words, connector)
      case words
      in [/\A\d{4}\z/, 'census', *]
        return false if @year

        @year = @words.shift(2).first.to_i
      in [word, *] if CensusVocabulary::PLACES.key?(word)
        return false if @adjective

        @adjective = @words.shift.downcase
      else
        parse_clause(words, connector)
      end
    end

    def parse_clause(words, connector)
      clause = numeric(words) || descriptive(words) || vocabulary(words)
      return @clauses << clause if clause

      @keywords << (connector || @words.shift)
    end

    def conjunction?
      (@adjective || @clauses.any?) && @words.first.casecmp?('and')
    end

    def numeric(words)
      case words
      in [event, 'before' | 'after' | 'in' => comparison, /\A[1-9]\d{3}\z/ => year, *] if YEARS.key?(event)
        take(3, YEARS.fetch(event), COMPARISONS.fetch(comparison), year.to_i)
      in ['age' | 'aged', 'under' | 'over' => comparison, /\A\d{1,3}\z/ => age, *]
        take(3, :age, COMPARISONS.fetch(comparison), age.to_i)
      in ['age' | 'aged', /\A\d{1,3}\z/ => age, *] then take(2, :age, :eq, age.to_i)
      in ['under' | 'over' => comparison, /\A\d{1,3}\z/ => age, *]
        take(2, :age, COMPARISONS.fetch(comparison), age.to_i)
      else nil
      end
    end

    def vocabulary(words)
      match = BuildingPhrases.match(words) || CensusVocabulary.match(words)
      take(*match) if match
    end

    def descriptive(words)
      case words
      in ['school', 'teacher' | 'teachers', *] then take(2, :occupation, :school, 'school teacher')
      in ['teacher' | 'teachers', *] then take(1, :occupation, :cont, 'teacher')
      in ['women' | 'female' | 'men' | 'male' => sex, *]
        take(1, :sex, :in, %w[women female].include?(sex) ? 'F' : 'M')
      in [key, /\A[[:alpha:]'’-]+\z/, *] if TEXT.key?(key)
        take(2, TEXT.fetch(key), :cont, @words[1]) unless street_suffix?(key)
      else
        nil
      end
    end

    # Preserve a free-text address such as “State Street Ithaca”.
    def street_suffix?(key)
      key == 'street' && @keywords.any?
    end

    def take(size, field, operator, value)
      @words.shift(size)
      Clause.new(field, operator, value)
    end

    def readings
      variants = @adjective ? alternatives : { 'filters' => [] }
      variants.filter_map do |key, extra|
        clauses = @clauses + extra
        next if clauses.empty? || clauses.map(&:field).uniq.size != clauses.size

        Reading.new(key, clauses, @keywords.join(' '), @year)
      end
    end

    def alternatives
      CensusVocabulary.alternatives(@adjective).to_h do |field, value|
        [field.to_s, [Clause.new(field, :eq, value)]]
      end
    end
  end
end
