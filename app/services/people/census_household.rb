# frozen_string_literal: true

module People
  class CensusHousehold
    Result = Data.define(:fellows, :head, :members)

    def self.call(record:, readable:)
      new(record:, readable:).call
    end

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

    def call(candidates: @record.fellows.to_a)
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

      # 1940 also used this field for markers such as T, which identify no individual household.
      @record.year == 1950 || (@record.year == 1940 && @record.family_id.match?(/\A0*[1-9][0-9]*\z/))
    end
  end
end
