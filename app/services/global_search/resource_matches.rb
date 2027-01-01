# frozen_string_literal: true

module GlobalSearch
  # Use live destination fields for criteria and the indexed document for
  # residual words. Deduplicate before pagination, retaining the source ID
  # for the normal ownership check and evidence display.
  class ResourceMatches
    NAMES = %w[first_name_cont last_name_cont first_name_or_last_name_cont].freeze

    def initialize(choice, ranking)
      @choice = choice
      @type = choice.type
      @filters = choice.filters
      @records = ranking.scope(@type)
      @documents = ranking.visible_documents.where(result_type: @type)
    end

    # @return [ActiveRecord::Relation<SearchDocument>] Stable destination order.
    def documents
      matches = matching_keywords(visible_evidence)
      fields = 'DISTINCT ON (result_id) result_type, result_id, source_type, source_id, NULL::float AS score'
      winners = matches.select(fields).order(:result_id, :source_type, :source_id)
      SearchDocument.from(winners, :search_documents).order(:result_id)
    end

    # A photograph is its own evidence. Fetch the record and evaluate its
    # interval in the same statement so a later edit cannot change the date
    # between selecting the match and rendering the evidence.
    # @return [ActiveRecord::Relation<Photograph>] Readable photographs matching the reading.
    def photographs
      photos = @records.ransack!(@filters).result
      date = @choice.reading.clauses.find { |clause| clause.field == :photograph_year }
      photos = dated(photos, date) if date
      return photos if keywords.empty?

      photos.where(id: matching_keywords(@documents).select(:result_id))
    end

    private

    def matching_keywords(documents)
      return documents if keywords.empty?

      documents.where('search_vector @@ ?::tsquery', Terms.compile(keywords))
    end

    def keywords = @choice.reading.keywords

    def visible_evidence
      case @type
      when 'person' then people
      when 'building' then buildings
      end
    end

    def people
      people = @records.ransack!(@filters.except(*NAMES)).result
      names = @filters.slice(*NAMES)
      return destinations(people) if names.empty?

      matching_names(people, names)
    end

    def matching_names(people, names)
      preferred = people.ransack!(names).result
      variants = PersonName.ransack!(names).result.where(person_id: people.select(:id))
      @documents.where(source_type: 'person', source_id: preferred.select(:id))
                .or(@documents.where(source_type: 'person_name', source_id: variants.select(:id)))
    end

    def buildings
      buildings = @records.ransack!(@filters.except('street_name_cont')).result
      return street_matches(buildings) if @filters.key?('street_name_cont')
      return address_documents.where(result_id: buildings.select(:id)) if @choice.address

      destinations(buildings)
    end

    def address_documents
      rows = @documents.where(source_type: 'address')
      return rows unless @choice.address

      rows.where('search_vector @@ ?::tsquery', Terms.compile(@choice.address))
    end

    def street_matches(buildings)
      addresses = Address.ransack!(name_cont: @filters.fetch('street_name_cont')).result
      address_documents.where(source_id: addresses.select(:id), result_id: buildings.select(:id))
    end

    def destinations(records)
      scope = @documents.where(result_id: records.select(:id))
      keywords.empty? ? scope.where(source_type: @type) : scope
    end

    # A single date has no end. A range needs both boundaries. “In” accepts
    # overlap, while “before” and “after” must hold for the whole period.
    def dated(photos, date)
      first = Date.new(date.value)
      last = first.end_of_year
      singles = photos.where(date_type: %i[year month day], date_end: nil)
      ranges = photos.where(date_type: %i[years months days]).where('date_end >= date_start')
      case date.operator
      when :eq
        singles.where(date_start: first..last).or(ranges.where('date_start <= ? AND date_end >= ?', last, first))
      when :lt then singles.where('date_start < ?', first).or(ranges.where('date_end < ?', first))
      when :gt then singles.or(ranges).where('date_start > ?', last)
      end
    end
  end
end
