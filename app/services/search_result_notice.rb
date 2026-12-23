# frozen_string_literal: true

# Describes why record navigation returned the visitor to the grid.
module SearchResultNotice
  class << self
    # @param record [Person, Building, CensusRecord] The authorized record outside the results.
    # @param navigation [Hash, nil] The resolved criteria sent back to the grid.
    # @return [String] Plain text for the grid's flash notice.
    def call(record:, navigation:)
      address = record.primary_street_address if record.is_a?(Building)
      name = (address.presence || record.name.presence || "Record ##{record.id}").squish.truncate(100)
      search = describe_search(record, navigation)
      return "#{name} isn’t in the results for the filters shown below." unless search

      "You searched #{search}. #{name} isn’t in those results."
    end

    private

    # Describe a few common searches. The grid already shows the full criteria.
    def describe_search(record, navigation)
      return if Current.locality_id

      criteria = navigation.to_h.symbolize_keys.except(:results, :sort).compact_blank
      case record
      when Building
        'for nearby buildings' if criteria.keys == [:near]
      when Person
        last_name_search(criteria, record.class, :names_last_name, 'for people with the')
      when CensusRecord
        last_name_search(criteria, record.class, :last_name, "the #{record.census_definition.name} for the")
      end
    end

    def last_name_search(criteria, model, field, description)
      return unless criteria.keys == [:s] && criteria[:s].is_a?(Hash)

      filters = criteria[:s].stringify_keys
      predicate = "#{field}_eq"
      return unless filters.keys == [predicate]

      value = filters[predicate]
      return unless value.is_a?(String)

      value = value.squish
      return if value.blank? || value.length > 60

      label = Translator.filter(model, :last_name).downcase
      "#{description} #{label} #{value}"
    end
  end
end
