# frozen_string_literal: true

module CensusRecords
  # Assembles the full detail page for an already authorized census row.
  module BuildDetailPage
    Result = Data.define(:page, :indexable)

    # @param record [CensusRecord] The record authorized by the caller.
    # @param readable [Proc] Checks both year and record access for related rows.
    # @param navigation [ShowViewModel::Navigation, nil] The caller's private navigation context.
    # @return [Result] The page and its eligibility for indexing.
    def self.call(record:, ability:, readable:, people_visible:, public_document:, navigation:, url_options:)
      source = PublicRecord.new(record, url_options:)
      access = PublicAccess.new(source.definition)
      publish_metadata = public_document && access.readable?(record)
      suggest_matches = record.person_id.nil? && ability.can?(:review, record)
      evidence = LoadDetailEvidence.call(record:, readable:, suggest_matches:)
      page = ShowViewModel.new(
        record:, source:, evidence:, navigation:, ability:, people_visible:, public_document:, publish_metadata:
      )
      Result.new(page:, indexable: publish_metadata && access.indexable?)
    end
  end
end
