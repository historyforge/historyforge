# frozen_string_literal: true

module Buildings
  class Summary
    Result = Data.define(:paragraph, :source_links)
    NO_SUMMARY = Result.new(paragraph: nil, source_links: [].freeze)
    DETAILS_LINK = { label: 'Building details', url: '#building-details' }.freeze

    def self.call(building:, evidence:)
      new(building:, evidence:).call
    end

    def initialize(building:, evidence:)
      @building = building
      @evidence = evidence
    end

    def call
      observations_by_origin = @evidence.census_observations.group_by(&:origin_building_id)
      direct = observations_by_origin.fetch(@building.id, [])
      predecessors = @evidence.incoming_history.uniq(&:predecessor_id).filter_map do |transition|
        observations = observations_by_origin[transition.predecessor_id]
        [transition.predecessor, observations] if observations.present?
      end

      facts = [dates, alternate_address].compact
      facts = [building_description].compact if facts.empty?
      facts << "appears in the census with #{resident_counts(direct)}" if direct.any?
      predecessors.each do |predecessor, observations|
        address = street_address(predecessor)
        title = name(predecessor, address)
        label = title ? " called #{title}" : (" at #{address}" if address)
        facts << "has census evidence from a predecessor#{label}, with #{resident_counts(observations)}"
      end
      return NO_SUMMARY if facts.empty?

      paragraph = facts.map.with_index { |fact, index| "#{index.zero? ? subject : 'It'} #{fact}." }.join(' ')
      cited = direct + predecessors.flat_map(&:last)
      Result.new(paragraph: paragraph.freeze, source_links: source_links(cited))
    end

    private

    def subject
      address = street_address(@building)
      title = name(@building, address)
      place = @building.locality&.name.presence || @building.primary_address.try(:city).presence
      place = "the #{place}" if place&.match?(/\A(?:City|Town|Village|Borough|County|Township) of /)
      lead = title || address || 'This building'
      lead += " at #{address}" if title && address
      lead += " in #{place}" if place
      lead
    end

    def street_address(building)
      (building.address || building.addresses.first)&.address(place: nil)&.squish&.presence
    end

    def name(building, address)
      return unless building.proper_name?

      title = building.name.squish.presence
      return if title == address || title == [address, building.locality&.name].compact.join(' ')

      title
    end

    def dates
      dates = []
      if @building.year_earliest?
        dates << "built #{dated_year(@building.year_earliest, @building.year_earliest_circa?)}"
      end
      if @building.year_latest?
        dates << "demolished #{dated_year(@building.year_latest, @building.year_latest_circa?)}"
      elsif @building.year_latest_circa?
        dates << 'demolished in an unknown year'
      end
      "was #{dates.to_sentence}" if dates.any?
    end

    def dated_year(year, circa)
      circa ? "circa #{year}" : "in #{year}"
    end

    def alternate_address
      primary = street_address(@building)
      alternates = @building.addresses.filter_map do |address|
        next if address.is_primary? || !address.year?

        recorded = address.address(place: nil).squish.presence
        [address.year, recorded] if recorded && !recorded.casecmp?(primary.to_s)
      end
      return if alternates.empty?

      year, recorded = alternates.max
      "has an alternate address of #{recorded} recorded as of #{year}"
    end

    def building_description
      architects = @building.architects.map(&:name).sort
      return "was designed by #{architects.to_sentence}" if architects.any?

      types = @building.building_types.map(&:name)
      return "is listed under #{types.to_sentence} in the building record" if types.any?

      construction = []
      stories = @building.stories
      if stories
        stories = stories.to_i if (stories % 1).zero?
        construction << "#{stories} #{stories == 1 ? 'story' : 'stories'}"
      end
      frame = @building.frame_type_name
      construction << "#{frame.downcase} framing" if frame
      lining = @building.lining_type_name
      construction << "#{lining.downcase} lining" if lining
      "is listed with #{construction.to_sentence}" if construction.any?
    end

    def resident_counts(observations)
      observations.group_by(&:year).sort.map do |year, rows|
        count = rows.uniq(&:record_id).size
        "#{count} #{count == 1 ? 'resident' : 'residents'} in #{year}"
      end.to_sentence
    end

    def source_links(observations)
      years = observations.map(&:year).uniq.sort
      links = years.map { |year| { label: "#{year} census".freeze, url: "#building-census-#{year}".freeze }.freeze }
      [DETAILS_LINK, *links].freeze
    end
  end
end
