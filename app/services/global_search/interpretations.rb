# frozen_string_literal: true

module GlobalSearch
  # Parse a leading collection once. A collection named in the text can
  # narrow a visitor's selection, never override it.
  class Interpretations
    PREFIXES = { 'people' => 'person', 'persons' => 'person', 'buildings' => 'building',
                 'photo' => 'photograph', 'photograph' => 'photograph',
                 'photos' => 'photograph', 'photographs' => 'photograph' }.freeze

    def initialize(text, filter, ranking)
      @ranking = ranking
      @filter = filter
      first, rest = text.squish.split(' ', 2)
      @named = PREFIXES[first.downcase]
      @text = @named ? rest : text.squish
    end

    # @return [Array<CensusFilters, ResourceFilters>] Readings available now.
    def options
      return [] if @text.blank? || conflict?
      if destination == 'photograph' || (!destination && @text.match?(/\A(?:caption|description|taken|dated) /i))
        return photos
      end

      readings = Phrases.new(@text).call
      choices = []
      choices.concat(CensusFilters.options(readings, @ranking)) unless @named
      choices + resources(readings)
    end

    private

    def conflict?
      @named && @filter && @filter != @named
    end

    def destination
      @named || @filter
    end

    def resources(readings)
      types = %w[person building]
      types &= [destination] if destination
      readings.flat_map do |reading|
        next [] if reading.year

        types.filter_map { |type| ResourceFilters.new(type, reading).compile }
      end
    end

    def photos
      reading = PhotographPhrases.new(@text).call
      return [] unless reading

      [ResourceFilters.new('photograph', reading).compile].compact
    end
  end
end
