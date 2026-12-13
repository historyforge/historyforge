# frozen_string_literal: true

require 'csv'

module People
  # Compares suggested ranks with existing census links for a repeatable sample.
  # Name variants and birth-year estimates may already incorporate the sampled row.
  class MatchingDiagnostic
    KEY_COLUMNS = %w[census_year census_record_id person_id].freeze
    COLUMNS = (KEY_COLUMNS + %w[
      census_name person_name census_matching_birth_year person_birth_year birth_year_discrepancy
      rank suggestion_count failure_reason other_linked_household_member appearance_in_another_census_year status
      household_connections household_suggestion_count primary_name_differs first_suggested_person_id first_suggested_name
      full_name_frequency linked_adaptive_age_match adaptive_suggestion_count
    ]).freeze

    # @param sample_size [Integer] Maximum sample size when no manifest is supplied.
    # @param seed [Integer] Random seed for repeatable sampling of unchanged data.
    # @param reviewer_id [Integer, nil] Limit sampling to recorded first links by this reviewer.
    # @param manifest [String, nil] CSV path supplying the census year, record ID, and person ID.
    # @param household [Boolean] Run the application's unified ranking using all rows in the
    #   local database as visible evidence. The default evaluates conventional matching alone.
    def initialize(sample_size:, seed:, reviewer_id: nil, manifest: nil, household: false)
      @sample_size = sample_size
      @seed = seed
      @reviewer_id = reviewer_id
      @manifest = manifest
      @household = household
    end

    # @param csv [CSV] Open CSV writer that receives one row for each sample key.
    # @return [Hash] Counts of evaluated ranks, misses, and skipped links.
    def write(csv)
      keys = sample_keys
      single_census = CensusRecords::OnlyOneCensusYear.call
      ranks = Hash.new(0)
      failures = Hash.new(0)
      skipped = Hash.new(0)
      csv << COLUMNS
      keys.each do |key|
        row = evaluate(key, single_census:)
        csv << COLUMNS.map { |column| row[column.to_sym] }
        if row[:status] != :evaluated
          skipped[row[:status]] += 1
        elsif row[:rank]
          ranks[row[:rank]] += 1
        else
          failures[row.fetch(:failure_reason)] += 1
        end
      end

      {
        sampled: keys.size,
        evaluated: ranks.values.sum + failures.values.sum,
        linked_person_suggested: ranks.values.sum,
        ranked_first: ranks[1],
        ranked_2_to_5: (2..5).sum { |rank| ranks[rank] },
        ranked_6_or_lower: ranks.sum { |rank, count| rank >= 6 ? count : 0 },
        missing: failures.values.sum,
        failure_reasons: failures.sort.to_h,
        skipped: skipped.sort.to_h
      }
    end

    private

    def sample_keys
      return manifest_keys if @manifest

      keys = @reviewer_id ? reviewer_keys : linked_keys
      keys.sort.sample(@sample_size, random: Random.new(@seed))
    end

    def linked_keys
      CensusYears::YEARS.flat_map do |year|
        CensusRecord.for_year(year).where.not(person_id: nil).pluck(:id, :person_id).map do |record_id, person_id|
          [year, record_id, person_id]
        end
      end
    end

    def reviewer_keys
      years_by_type = CensusYears::YEARS.index_by { |year| CensusRecord.for_year(year).name }
      connections = {}
      PaperTrail::Version.where(whodunnit: @reviewer_id.to_s, event: 'update', item_type: years_by_type.keys)
                        .find_each do |version|
        before, after = version.changeset&.fetch('person_id', nil)
        next unless before.nil? && after

        key = [years_by_type.fetch(version.item_type), version.item_id, after.to_i]
        connections[key] = [connections[key], version.created_at].compact.max
      end

      created_at = Person.where(id: connections.keys.map(&:last).uniq).pluck(:id, :created_at).to_h
      connections.filter_map do |key, linked_at|
        created = created_at[key.last]
        # Creating a Person from a census record can log a connection by the same reviewer.
        # Use people who were already present before the day of the link.
        key if created && created.to_date < linked_at.to_date
      end
    end

    def manifest_keys
      table = CSV.read(@manifest, headers: true)
      unless KEY_COLUMNS.all? { |column| table.headers.include?(column) }
        raise ArgumentError, "Manifest must contain #{KEY_COLUMNS.join(', ')}"
      end

      table.map do |row|
        values = KEY_COLUMNS.map { |column| Integer(row[column].to_s, 10, exception: false) }
        unless CensusYears::YEARS.include?(values.first) && values.all? { |value| value&.positive? }
          raise ArgumentError, 'Manifest contains an invalid census year, census record ID, or person ID'
        end

        values
      end.uniq
    end

    def evaluate(key, single_census:)
      year, record_id, person_id = key
      row = { census_year: year, census_record_id: record_id, person_id: }
      record = CensusRecord.for_year(year).find_by(id: record_id)
      return row.merge(status: :record_missing) unless record
      return row.merge(status: :link_changed) unless record.person_id == person_id

      person = record.person
      return row.merge(status: :person_missing) unless person

      matcher = LikelyMatches.new(record:, single_census:)
      # Keep the stored link for the manifest while the household matcher uses only other years.
      # This offline diagnostic has access to all rows in the local database.
      readable = ->(_appearance) { true } if @household
      suggestions = matcher.call(readable:)
      index = suggestions.index { |suggestion| suggestion.person.id == person_id }
      matching_year = matcher.matching_birth_year
      failure_reason = matcher.exclusion_reason(person:, suggestions:) unless index
      other_year = CensusYears::YEARS.any? do |census_year|
        census_year != year && CensusRecord.for_year(census_year).exists?(person_id:)
      end
      linked_household_member = record.family_id.present? && record.locality_id.present? && linked_household_member?(record)
      row.merge(
        census_name: record.name,
        person_name: person.name,
        census_matching_birth_year: matching_year,
        person_birth_year: person.birth_year,
        birth_year_discrepancy: matching_year && person.birth_year && person.birth_year - matching_year,
        rank: index && index + 1,
        suggestion_count: suggestions.size,
        household_connections: index && suggestions[index].household_evidence&.connections&.size,
        household_suggestion_count: suggestions.count(&:household_only?),
        primary_name_differs: primary_name_differs?(record, person),
        first_suggested_person_id: suggestions.first&.person&.id,
        first_suggested_name: suggestions.first&.person&.name,
        full_name_frequency: matcher.full_name_frequency,
        linked_adaptive_age_match: index && suggestions[index].adaptive_age_match,
        adaptive_suggestion_count: suggestions.count(&:adaptive_age_match),
        failure_reason:,
        other_linked_household_member: linked_household_member,
        appearance_in_another_census_year: other_year,
        status: :evaluated
      )
    end

    def primary_name_differs?(record, person)
      %i[first_name last_name].any? do |field|
        record.public_send(field).to_s.squish.downcase != person.public_send(field).to_s.squish.downcase
      end
    end

    def linked_household_member?(record)
      CensusHousehold.call(record:, readable: ->(_appearance) { true }).members.any? do |member|
        member.person_id && member.person_id != record.person_id
      end
    end
  end
end
