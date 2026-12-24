# frozen_string_literal: true

module Buildings
  module Save
    # Saves edits, transitions, and generated address history together.
    # @return [Boolean] Whether the save succeeded. Validation failures are added to the building.
    def self.run(building, attributes, split_origin: nil, combinations: nil, combination_destination: nil,
                 history_revision: nil)
      history_changes = split_origin || combinations || combination_destination
      Building.transaction(requires_new: true) do
        if history_changes
          Building.lock_history
          if building.persisted?
            building.reload(lock: 'FOR NO KEY UPDATE')
            if building.history_revision != history_revision
              building.assign_attributes(attributes)
              building.errors.add(:base, 'Predecessors changed while you were editing. Reload the building before saving.')
              raise ActiveRecord::RecordInvalid, building
            end
          end

          building.assign_attributes(attributes)

          SetSplitOrigin.call(building, **split_origin) if split_origin
          assign_combination_destination(building, **combination_destination) if combination_destination
          if combinations
            SaveCombination.new(building, combinations).call { building.save! }
          else
            building.save!
          end
        else
          building.update!(attributes)
        end

        BuildAddressHistory.new(building).perform
        true
      end
    rescue ActiveRecord::RecordInvalid => error
      unless error.record.equal?(building)
        building.errors.add(:base, error.record.errors.full_messages.to_sentence)
      end
      false
    end

    def self.assign_combination_destination(building, building_id: nil, year: nil)
      id = Integer(building_id.to_s, 10, exception: false)
      if building_id.present? && !id
        building.errors.add(:combined_into, 'must be a valid building')
        raise ActiveRecord::RecordInvalid, building
      end

      building.assign_attributes(combined_into_id: id, combined_year: id ? year : nil)
    end
    private_class_method :assign_combination_destination
  end
end
