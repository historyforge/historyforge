# frozen_string_literal: true

module GlobalSearch
  # Match controlled values from this installation, never from unpublished rows.
  module CensusVocabulary
    PLACES = { 'italian' => 'italy', 'german' => 'germany', 'irish' => 'ireland',
               'french' => 'france', 'polish' => 'poland', 'english' => 'england' }.freeze
    PREFIXES = {
      %w[father born in] => :pob_father, %w[mother born in] => :pob_mother, %w[born in] => :pob,
      %w[mother tongue] => :mother_tongue, %w[language spoken] => :language_spoken, %w[speaks] => :language_spoken
    }.freeze

    # @param words [Array<String>] Lowercase words starting at the current position.
    # @return [Array, nil] Number of words, field, predicate and canonical spelling.
    def self.match(words)
      prefix, field = PREFIXES.find { |key, _| words.take(key.length) == key }
      return unless prefix

      vocabulary = %i[pob pob_father pob_mother].include?(field) ? 'pob' : 'language'
      value = longest(vocabulary, words.drop(prefix.size))
      [prefix.length + value.split.size, field, :eq, value] if value
    end

    # @return [Hash{Symbol => String}] Independent interpretations for one adjective.
    def self.alternatives(adjective)
      place = names('pob', [PLACES.fetch(adjective)]).first
      language = names('language', [adjective]).first
      { pob: place, pob_father: place, pob_mother: place, mother_tongue: language, language_spoken: language }.compact
    end

    def self.longest(vocabulary, rest)
      candidates = (1..rest.size).map { |size| rest.take(size).join(' ') }
      names(vocabulary, candidates).max_by(&:length)
    end

    def self.names(vocabulary, values)
      Term.joins(:vocabulary).where(vocabularies: { machine_name: vocabulary })
          .where('lower(terms.name) IN (?)', values).order(:id).pluck(:name)
    end
    private_class_method :names, :longest
  end
end
