# frozen_string_literal: true

module Photographs
  # Process one batch of history at a time and commit each photograph
  # separately. A failed save stops the run. Completed rows are safe to skip.
  class RecoverDates
    # @param report [IO] One JSON object per photograph, including unchanged rows.
    # @param apply [Boolean] Only true permits writes.
    def initialize(report:, apply: false)
      @report = report
      @apply = apply
    end

    # @return [Hash] Counts by outcome.
    def call
      counts = Hash.new(0)
      Photograph.unscope(:preload).find_in_batches(batch_size: 200) do |batch|
        history = DateHistory.for(batch.map(&:id))
        batch.each do |photo|
          result = process(photo, history[photo.id])
          @report.puts({ id: photo.id, date_text: photo.date_text, **result }.to_json)
          counts[result[:status]] += 1
        end
      end
      counts
    end

    private

    def process(photo, history)
      result = DateRecovery.new(photo, history).decision
      return result unless @apply && result[:status] == :candidate

      previous = photo.attributes
      photo.with_lock do
        next { status: :review, reason: 'Concurrent edit' } if photo.attributes != previous

        photo.update!(**result.slice(:date_type, :date_start, :date_end), comment: 'Recovered photograph date')
        result.merge(status: :saved)
      end
    end
  end
end
