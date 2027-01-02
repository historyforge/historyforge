# frozen_string_literal: true

module GlobalSearch
  # Plain-text excerpts from the winning public descriptions. Only the view
  # adds markup, so text resembling HTML cannot supply its own highlight tags.
  class Passages
    WORD = /[[:alnum:]]+/
    RADIUS = 15
    Passage = Data.define(:text, :matches)

    # @param hits [Array<Search::Hit>] Results on the current page.
    # @param query [String] The visitor's validated search text.
    # @return [Hash{ApplicationRecord => Passage}] Excerpts keyed by matching source.
    def self.call(hits, query)
      descriptions = {}
      hits.each do |hit|
        source = hit.source
        next unless source.is_a?(Person) || source.is_a?(Photograph)
        next if source.description.blank?

        text = CGI.unescapeHTML(ActionController::Base.helpers.strip_tags(source.description)).squish
        descriptions[source] = text if text.present?
      end
      return {} if descriptions.empty?

      matches = matching_words(descriptions.values, query)
      descriptions.transform_values { |text| Passage.new(window(text, matches), matches) }
    end

    # Compare distinct spellings once per page using the same English stemmer
    # as the description index. Keep original case for display.
    def self.matching_words(texts, query)
      words = texts.flat_map { |text| text.scan(WORD) }.uniq
      ApplicationRecord.connection.select_values(<<~SQL, 'Search excerpt matches', [words.to_json, query]).to_set
        SELECT word FROM jsonb_array_elements_text($1) AS words(word)
        WHERE ts_lexize('english_stem', word) && tsvector_to_array(to_tsvector('english', $2))
      SQL
    end
    private_class_method :matching_words

    # Preserve whole, space-delimited words and numbers at both edges.
    def self.window(text, matches)
      return text if text.length <= 180

      words = text.split
      center = words.index { |word| word.scan(WORD).any? { |part| matches.include?(part) } }
      return text.truncate_words(RADIUS * 2, omission: '…') unless center

      first = [center - RADIUS, 0].max
      last = center + RADIUS
      passage = words[first..last].join(' ')
      passage.prepend('…') if first.positive?
      passage << '…' if last < words.size - 1
      passage
    end
    private_class_method :window
  end
end
