# frozen_string_literal: true

module GlobalSearch
  # Only explicitly named building types and recorded counts become filters.
  module BuildingPhrases
    # @return [Array, nil] Words consumed, field, comparison and value.
    def self.match(words)
      case words
      in ['on' | 'at', *] then address(words)
      in [/\A\d{1,3}(?:\.\d+)?\z/ => count, 'story' | 'stories', *]
        [2, :stories, :eq, count] if count.to_f.positive?
      in ['as', 'of', /\A\d{4}\z/ => year, *]
        [3, :as_of_year, :eq, year.to_i]
      in ['type', name, *] then building_type(name)
      in [name, 'building' | 'buildings', *] then building_type(name)
      else nil
      end
    end

    # Stop at the street suffix so dates and other clauses stay independent.
    def self.address(words)
      tokens = words.map { |word| word.delete_suffix('.') }
      start = AddressTerms::HOUSE_NUMBER.match?(tokens[1]) ? 2 : 1
      suffix = AddressTerms.suffix_index(tokens, start:)
      [suffix + 1, :address, :match, words[1..suffix].join(' ')] if suffix
    end

    def self.building_type(name)
      type = BuildingType.find_by(name:)
      [2, :building_types_id, :in, type.id.to_s] if type
    end
    private_class_method :building_type, :address
  end
end
