# frozen_string_literal: true

module People
  class LikelyMatches
    # Follows already-linked people into other censuses and evaluates people in their households.
    # Each path crosses one connecting person. Large or ambiguous households are skipped.
    class HouseholdMatches
      MAX_HOUSEHOLD_SIZE = 100

      # @param record [CensusRecord] The source row.
      # @param readable [Proc] Receives a census row and returns whether it is visible to the reviewer.
      # @param birth_year [Integer, nil] The source year estimate, if available.
      def initialize(record:, readable:, birth_year:)
        @record = record
        @readable = readable
        @birth_year = birth_year
      end

      # @param conventional_ids [Set<Integer>] People already shortlisted by name.
      #   Their household paths can be retained for inspection even when they
      #   would not independently qualify the person for inclusion.
      # @return [Array<AssessHouseholdCandidate::Match>] Household matches before the final rank and limit.
      def call(conventional_ids: Set.new)
        return [] if @record.family_id.blank? || @record.locality_id.blank? || !@readable.call(@record)

        anchor_ids = linked_household_member_ids
        return [] if anchor_ids.empty?

        paths = candidate_paths(anchor_ids)
        return [] if paths.empty?

        people = Person.where(id: paths.keys, sex: @record.sex)
        name_ranks = MatchingNames.new(@record).household_ranks(people:, appearances: paths.values.flat_map(&:keys))
        assessment = AssessHouseholdCandidate.new(record: @record, birth_year: @birth_year)
        people.filter_map do |person|
          assessment.call(person:, paths: paths.fetch(person.id), rank: name_ranks[person.id],
                          conventional: conventional_ids.include?(person.id))
        end
      end

      private

      def linked_household_member_ids
        members = CensusHousehold.call(record: @record, readable: @readable).members
        return [] if members.size >= MAX_HOUSEHOLD_SIZE

        members.filter_map(&:person_id).uniq - [@record.person_id]
      end

      def candidate_paths(anchor_ids)
        # Each candidate appearance keeps one row per connecting person.
        paths = Hash.new { |candidates, id| candidates[id] = {} }
        CensusHousehold.each_group(records: other_appearances(anchor_ids), readable: @readable) do |anchors, members|
          next if members.size > MAX_HOUSEHOLD_SIZE

          members.each do |appearance|
            id = appearance.person_id
            next if id.nil? || appearance.sex != @record.sex || anchor_ids.include?(id)

            connections = paths[id][appearance] ||= {}
            anchors.each { |anchor| connections[anchor.person_id] ||= anchor }
          end
        end
        paths
      end

      def other_appearances(anchor_ids)
        (CensusYears::YEARS - [@record.year]).flat_map do |year|
          CensusRecord.for_year(year).where(person_id: anchor_ids).in_census_order.order(:id).select(&@readable)
        end
      end
    end
  end
end
