# frozen_string_literal: true

module Buildings
  module Save
    def self.run(building, attributes, split_origin: nil, combinations: nil, history_revision: nil)
      if split_origin || combinations
        Building.transaction(requires_new: true) do
          Building.lock_history
          if building.persisted?
            building.reload(lock: 'FOR NO KEY UPDATE')
            unless building.history_revision == history_revision
              building.errors.add(:base, 'Predecessors changed while you were editing. Reload the building before saving.')
              next false
            end
          end

          building.assign_attributes(attributes)
          SetSplitOrigin.call(building, **split_origin) if split_origin
          if combinations
            SaveCombination.new(building, combinations).call { building.save! }
          else
            building.save!
          end
          true
        end
      else
        building.update!(attributes)
      end.tap do |saved|
        BuildAddressHistory.new(building).perform if saved
      end
    rescue ActiveRecord::RecordInvalid => error
      unless error.record.equal?(building)
        building.errors.add(:base, error.record.errors.full_messages.to_sentence)
      end
      false
    end
  end
end
