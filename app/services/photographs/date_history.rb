# frozen_string_literal: true

module Photographs
  # PaperTrail update snapshots contain the values before the edit, even
  # when object_changes is absent. A removal alone cannot establish intent.
  class DateHistory
    FIELDS = %w[date_type date_start date_end date_text].freeze

    # @return [Hash] Last populated interval and label per photograph, for review.
    def self.for(ids)
      history = Hash.new { |hash, id| hash[id] = {} }
      snapshots(ids).each do |id, version, object|
        record(history[id], version, snapshot(object))
      end
      history
    end

    def self.snapshots(ids)
      PaperTrail::Version.where(item_type: 'Photograph', item_id: ids, event: 'update')
                         .order(:created_at, :id).pluck(:item_id, :id, :object)
    end

    def self.record(entry, version, fields)
      entry[:previous_label] = fields['date_text'] if fields['date_text'].present?
      return if fields['date_start'].blank? && fields['date_end'].blank?

      entry[:previous_dates] = fields.except('date_text').merge('version' => version)
    end

    # Read only scalar date fields. Legacy YAML contains tagged Ruby objects
    # elsewhere in the snapshot which must not be instantiated.
    def self.snapshot(object)
      Psych.parse(object).root.children.each_slice(2).each_with_object({}) do |(key, value), fields|
        fields[key.value] = value.value if FIELDS.include?(key.value)
      end
    end
    private_class_method :snapshot, :snapshots, :record
  end
end
