# frozen_string_literal: true

module Buildings
  class Merge
    class TransitionConflict < StandardError; end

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
        merge_photographs
        target.save!
        source.destroy!
        if BuildAddressHistory.new(target).perform == false
          raise ActiveRecord::RecordNotSaved, 'Could not update merged address history'
        end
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
      source.addresses.each do |address|
        next if target.addresses.any? { |addr| addr.equals?(address) }

        address.update!(building_id: target.id, is_primary: false)
      end
      target.addresses.reload
    end

    def merge_building_data
      source.attributes.keys.each do |attr|
        next if BuildingHistory::HISTORY_COLUMNS.include?(attr)
        next if attr =~ /created|updated|reviewed|address|name/
        create_or_append(attr)
      end
      target.name = source.name if target.name.blank?
      create_or_append(:architect_ids)
    end

    def merge_census_records
      CensusYears.each do |year|
        "Census#{year}Record".constantize.where(building_id: source.id).each do |record|
          record.update!(building_id: target.id)
        end
      end
    end

    def merge_photographs
      source.photos.each do |photo|
        photo.buildings << target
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
