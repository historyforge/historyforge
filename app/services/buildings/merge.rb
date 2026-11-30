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
        Building.where(id: [source.id, target.id]).order(:id).lock.load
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
      links = BuildingTransition.where(predecessor: source).or(BuildingTransition.where(successor: source))
      links.order(:id).each do |link|
        endpoints = {
          predecessor: link.predecessor_id == source.id ? target : link.predecessor,
          successor: link.successor_id == source.id ? target : link.successor,
        }
        other = BuildingTransition.find_by(endpoints)
        if other
          unless other.transition_type == link.transition_type && other.effective_year == link.effective_year
            raise TransitionConflict, 'The buildings have conflicting historical transitions. Correct the links before merging.'
          end
          link.destroy!
        else
          link.update!(endpoints)
        end
      end
    rescue ActiveRecord::RecordInvalid => error
      raise TransitionConflict, "The historical transition cannot be transferred: #{error.record.errors.full_messages.to_sentence}."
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
        next if %w[parent_id hive_year].include?(attr) # merge_transitions already moved the split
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
