# frozen_string_literal: true

module Buildings
  module Update
    def self.run(building, params)
      success = if params.key?(:predecessor_groups_attributes)
                  update_history(building, params)
                else
                  building.update(params)
                end
      BuildAddressHistory.new(building).perform if success
      success
    end

    def self.update_history(building, params)
      Building.transaction do
        Building.lock_history
        building.with_lock('FOR NO KEY UPDATE') do
          if params[:predecessor_revision] != building.predecessor_revision
            building.errors.add(:base, 'Predecessors changed while you were editing. Reload the building before saving.')
            next false
          end
          building.update(params.except(:predecessor_revision))
        end
      end
    end
    private_class_method :update_history
  end
end
