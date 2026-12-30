# frozen_string_literal: true

module GlobalSearch
  # Use live destination fields for criteria and the indexed document for
  # residual words. Deduplicate before pagination, retaining the source ID
  # for the normal public ownership check and evidence display.
  class ResourceMatches
    NAMES = %w[first_name_cont last_name_cont first_name_or_last_name_cont].freeze

    def initialize(choice, ranking)
      @choice = choice
      @type = choice.type
      @filters = choice.filters
      @records = ranking.scope(@type)
      @documents = ranking.public_documents.where(result_type: @type)
    end

    # @return [ActiveRecord::Relation<SearchDocument>] Stable destination order.
    def documents
      matches = public_evidence
      matches = matches.where('search_vector @@ ?::tsquery', Terms.compile(keywords)) if keywords.present?
      matches.select('DISTINCT ON (result_id) result_type, result_id, source_type, source_id, NULL::float AS score')
             .order(:result_id, :source_type, :source_id)
    end

    private

    def keywords = @choice.reading.keywords

    def public_evidence
      case @type
      when 'person' then people
      when 'building' then buildings
      when 'photograph' then photographs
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

    def photographs
      photos = @records.ransack!(@filters).result
      date = @choice.reading.clauses.find { |clause| clause.field == :date_text }
      photos = dated(photos, date) if date
      destinations(photos)
    end

    # Only a literal four-digit year supports ordering. An uncertain or
    # compound label is searchable without inferring a precise date.
    def dated(photos, date)
      return photos.where('date_text ~ ?', "(^|[^0-9])#{date.value}([^0-9]|$)") if date.operator == :eq

      dated = photos.where("btrim(date_text) ~ '^[0-9]{4}$'")
      if date.operator == :lt
        dated.where('btrim(date_text) < ?', date.value)
      else
        dated.where('btrim(date_text) > ?', date.value)
      end
    end
  end
end
