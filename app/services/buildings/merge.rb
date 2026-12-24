# frozen_string_literal: true

module Buildings
  class Merge
    class TransitionConflict < StandardError; end

    MEDIA_ASSOCIATIONS = %i[photos audios videos narratives].freeze
    ADDRESS_FIELDS = %w[house_number prefix name suffix city postal_code year].freeze
    YEAR_FIELDS = %w[year_earliest year_earliest_circa year_latest year_latest_circa].freeze

    # @raise [TransitionConflict] The records' transitions or map annotations cannot be reconciled.
    # @raise [ActiveRecord::RecordInvalid] A transferred record or its derived address history could not be saved.
    def self.call(source:, target:)
      new(source:, target:).call
    end

    def initialize(source:, target:)
      @source = source
      @target = target
    end

    def call
      raise TransitionConflict, 'Choose two different buildings to merge.' if source == target

      Building.transaction(requires_new: true) do
        Building.lock_history
        [source, target].sort_by(&:id).each { |building| building.reload(lock: true) }
        merge_transitions
        merge_census_records
        merge_addresses
        merge_building_data
        merge_description
        merge_annotations
        merge_media
        target.save!
        source.destroy!
        BuildAddressHistory.new(target).perform
        target.audit_logs.create! message: "Merged ##{source.id} - #{source.name}"
      end
    end

    private

    attr_reader :source, :target

    def merge_transitions
      merge_history_fields(:parent_id, :hive_year)
      merge_history_fields(:combined_into_id, :combined_year)
      target.save!
      source.children.each { |child| child.update!(parent: target) }
      source.combined_from.each { |unit| unit.update!(combined_into: target) }
    rescue ActiveRecord::RecordInvalid => error
      raise TransitionConflict, "The historical transition cannot be transferred: #{error.record.errors.full_messages.to_sentence}."
    end

    def merge_history_fields(building_column, year_column)
      return unless source.public_send(building_column)

      fields = [building_column, year_column]
      values = source.attributes.slice(*fields.map(&:to_s))
      if target.public_send(building_column) && target.attributes.slice(*fields.map(&:to_s)) != values
        raise TransitionConflict, 'The buildings have conflicting historical transitions. Correct the links before merging.'
      end
      target.assign_attributes(values)
    end

    def merge_addresses
      transferred = target.addresses.to_set { |address| address.attributes.values_at(*ADDRESS_FIELDS) }
      source.addresses.each do |address|
        next unless transferred.add?(address.attributes.values_at(*ADDRESS_FIELDS))

        address.update!(building_id: target.id, is_primary: false)
      end
      # Dependent destruction must only see the addresses still owned by the source.
      source.addresses.reset
      target.addresses.reload
    end

    def merge_building_data
      source.attributes.keys.each do |attr|
        next if BuildingHistory::COLUMNS.include?(attr)
        next if YEAR_FIELDS.include?(attr)
        next if attr =~ /created|updated|reviewed|address|name/
        create_or_append(attr)
      end
      merge_years
      target.name = source.name if target.name.blank?
      create_or_append(:architect_ids)
    end

    def merge_years
      if target.year_earliest.nil? && source.year_earliest.present?
        target.year_earliest = source.year_earliest
        target.year_earliest_circa = source.year_earliest_circa
      end
      return if target.year_latest.present?

      if source.year_latest.present?
        target.year_latest = source.year_latest
        target.year_latest_circa = source.year_latest_circa
      elsif source.year_latest_circa?
        # The flag alone records a known demolition with an unknown year.
        target.year_latest_circa = true
      end
    end

    def merge_census_records
      CensusYears.each do |year|
        CensusRecord.for_year(year).where(building_id: source.id).each do |record|
          record.update!(building_id: target.id)
        end
      end
    end

    # Preserve Action Text's canonical attachment markup so saving the target
    # also attaches any embedded blobs before destroying the source.
    def merge_description
      incoming = source.description.body
      existing = target.description.body
      return if incoming.blank? || incoming == existing

      target.description = [existing, incoming].compact.map(&:to_html).reject(&:blank?).join("\n")
    end

    # The database permits one annotation per overlay and building.
    def merge_annotations
      existing_notes = target.annotations.index_by(&:map_overlay_id)
      source.annotations.includes(:map_overlay).each do |note|
        existing = existing_notes[note.map_overlay_id]
        if existing.nil?
          note.update!(building: target)
        elsif existing.annotation_text != note.annotation_text
          raise TransitionConflict, "The buildings have conflicting annotations for #{note.map_overlay.name}. " \
                                    'Reconcile the annotations before merging.'
        end
      end
      source.annotations.reset
      target.annotations.reset
    end

    def merge_media
      MEDIA_ASSOCIATIONS.each do |association|
        destination = target.public_send(association)
        incoming = source.public_send(association).to_a.uniq
        destination.concat(incoming - destination.to_a)
      end
    end

    def create_or_append(field)
      source_val = source.send(field)
      target_val = target.send(field)
      return if source_val.blank? || source_val == target_val

      if target_val.blank?
        target.send(:"#{field}=", source_val)
      elsif source_val.is_a?(String)
        target.send(:"#{field}=", [target_val, source_val].join("\r\n"))
      elsif source_val.is_a?(Array)
        target.send(:"#{field}=", target_val.concat(source_val).uniq)
      end
    end
  end
end
