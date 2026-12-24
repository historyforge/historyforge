# frozen_string_literal: true

module People
  # Applies census-specific boundaries and visibility to possible household peers.
  class CensusHousehold
    # Fellows are visible rows from the broad lookup. Members share an unambiguous
    # household with the source row. Head is nil unless the head is a visible peer.
    Result = Data.define(:fellows, :head, :members)

    # @param record [CensusRecord] The source row, excluded from the returned peers.
    # @param readable [Proc] Returns whether a census row may be shown.
    # @return [Result] Visible peers and safely inferred household members.
    def self.call(record:, readable:)
      new(record:, readable:).call
    end

    # @param records [Array<CensusRecord>] Visible anchor rows, which the caller
    #   has already authorized and may include more than one row in a household.
    # @param readable [Proc] Returns whether a peer may be included.
    # @yieldparam anchors [Array<CensusRecord>] Input rows sharing the inferred household.
    # @yieldparam members [Array<CensusRecord>] Visible household rows, including the representative anchor.
    # @return [void]
    def self.each_group(records:, readable:)
      records = records.select { |row| row.family_id.present? && row.locality_id.present? }
      CensusRecords::FindFamilyMembers.each_group(records) do |anchors, candidates|
        anchors.group_by { |row| new(record: row, readable:).context }.each_value do |context_anchors|
          record = context_anchors.first
          result = new(record:, readable:).call(candidates: candidates - [record])
          yield context_anchors, [record, *result.members] if result.members.any?
        end
      end
    end

    def initialize(record:, readable:)
      @record = record
      @readable = readable
    end

    # @param candidates [Array<CensusRecord>] Broad lookup results with the source
    #   row removed. Unreadable rows still help detect ambiguous boundaries.
    # @return [Result] Peers with visibility applied.
    def call(candidates: @record.fellows.to_a)
      if CensusRecords::FindFamilyMembers.transient_family_number?(year: @record.year, family_id: @record.family_id)
        return Result.new(fellows: [], head: nil, members: [])
      end

      fellows = candidates.select(&@readable)
      members = []
      head = nil
      if @record.family_id.present? && @record.locality_id.present?
        household_context = context
        household = candidates.select do |fellow|
          household_context == [fellow.ward, fellow.page_number, fellow.page_side].first(household_context.size)
        end
        heads = [@record, *household].select { |row| row.try(:relation_to_head).to_s.strip.casecmp?('head') }
        # An unreadable head still counts when checking for ambiguity.
        if heads.size <= 1
          members = fellows & household
          head = heads.first if members.include?(heads.first)
        end
      end
      Result.new(fellows:, head:, members:)
    end

    # @return [Array] The ward and, when a household number is only reliable within
    #   a sheet, the sheet number and side. This key is scoped to one broad lookup.
    def context
      if @record.building_id.present? || @record.dwelling_number.present? || household_number_spans_sheets?
        [@record.ward]
      else
        [@record.ward, @record.page_number, @record.page_side]
      end
    end

    private

    def household_number_spans_sheets?
      return false if @record.try(:enum_dist).blank?

      # Numbered 1940 households can continue onto another sheet.
      @record.year == 1950 || (@record.year == 1940 && @record.family_id.match?(/\A0*[1-9][0-9]*\z/))
    end
  end
end
