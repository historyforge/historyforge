# frozen_string_literal: true

# Public evidence from the winning document. Do not follow unscoped
# associations to infer where a name spelling or birthplace came from.
module GlobalSearchHelper
  # @return [String] Public heading for a search result.
  def search_hit_title(record)
    return record.name unless record.is_a?(Photograph)

    record.caption.presence || "Photograph ##{record.id}"
  end

  # @return [String] A detail URL independent of the visitor's grid state.
  def search_hit_path(record)
    return polymorphic_path(record) unless record.is_a?(CensusRecord)

    census_record_path(**record.census_definition.route_options, id: record.id)
  end

  # @return [Array<String>] Public details for the winning source and its owner.
  def search_hit_details(hit, choice: nil)
    record = hit.record
    case record
    when Person then search_person_details(record, hit.source, choice)
    when Building then building_details(record, hit.source, choice)
    when Photograph then photograph_details(record, choice)
    when CensusRecord
      census_details(record, choice)
    end
  end

  # @return [String, nil] Short plain-text passage, centered on a literal
  #   query word when possible. A stemmed match can lack a literal occurrence.
  def search_passage(source, query)
    return unless source.is_a?(Person) || source.is_a?(Photograph)
    return if source.description.blank?

    text = CGI.unescapeHTML(strip_tags(source.description)).squish
    return text if text.length <= 180

    # With a separator, Rails measures the radius in whole words.
    term = matching_word(text, query)
    return text.truncate_words(30, omission: '…') unless term

    excerpt(text, term, separator: ' ', radius: 15, omission: '…')
  end

  private

  # A preserved label can be missing or contain a transcription error.
  # Show the matched years without replacing the original evidence.
  def photograph_details(photo, choice)
    label = photo.date_text
    return [label] unless choice && choice.reading.clauses.any? { |clause| clause.field == :photograph_year }

    matched_years(photo, label)
  end

  def matched_years(photo, label)
    years = [photo.date_start.year, photo.date_end&.year].compact.uniq
    return [label] if (years - label.to_s.scan(/\b\d{4}\b/).map(&:to_i)).empty?

    details = ["Indexed under #{years.join('–')}"]
    details << "Original label “#{label}”" if label.present?
    details
  end

  # Name, address, occupation, industry and birthplace are already displayed.
  # Include the recorded answers for any additional selected criteria.
  def census_details(record, choice)
    fields = CensusRecords::PublicFields.new(record)
    details = census_location(record, fields) +
              [fields.value(:occupation), fields.value(:industry), birthplace(fields.value(:pob))]
    return details unless choice

    extra = choice.reading.clauses.map(&:field) - %i[first_name last_name street_name occupation industry pob]
    details + extra.map { |key| "#{GlobalSearch::CensusFilters::LABELS.fetch(key)} #{fields.value(key)}" }
  end

  # @return [Array<String>] Recorded address and, when distinct from the
  #   recorded municipality, the site's potentially modern locality name.
  def census_location(record, fields)
    place = fields.source_values(%i[state county city])
    address = [record.street_address, *place.values.reverse].compact_blank.join(', ')
    locality = record.locality&.short_name
    details = [address]
    details << "Locality: #{locality}" if locality.present? && !locality.casecmp?(place[:city].to_s)
    details
  end

  def building_details(building, source, choice)
    details = source.is_a?(Address) ? [source.address_with_year] : []
    return details unless choice

    fields = Buildings::DetailFields.new(building)
    details << "Built #{fields.year_earliest}" if building.year_earliest
    details << "Demolished #{fields.year_latest}" if building.year_latest
    details << fields.building_type
    details << pluralize(fields.stories, 'story') if fields.stories
    details
  end

  def search_person_details(person, source, choice)
    details = []
    details << name_evidence(source, person) if source.is_a?(PersonName)
    year = "#{'about ' if person.is_birth_year_estimated?}#{person.birth_year}" if person.birth_year
    details << birthplace(person.pob, year:)
    return details unless choice

    details + person_facts(person)
  end

  def person_facts(person)
    details = []
    details << "Died #{'about ' if person.is_death_year_estimated?}#{person.death_year}" if person.death_year
    details << Translator.option(:sex, person.sex) if person.sex.present?
    details
  end

  def matching_word(text, query)
    words = query.scan(/[[:alnum:]]+/).sort_by { |word| -word.length }
    folded = text.downcase
    words.find { |word| folded.include?(word.downcase) }
  end

  def name_evidence(source, person)
    return 'Matched a recorded spelling' if source.same_name_as?(person)

    "Also recorded as #{source.short_name}"
  end

  def birthplace(place, year: nil)
    return unless year || place.present?

    location = "in #{place}" if place.present?
    ['Born', year, location].compact.join(' ')
  end
end
