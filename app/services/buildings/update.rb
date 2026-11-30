# frozen_string_literal: true

module Buildings
  module Update
    def self.run(building, params)
      success = if params.key?(:predecessor_groups_attributes)
                  building.with_lock('FOR NO KEY UPDATE') do
                    if params[:predecessor_revision] != building.predecessor_revision
                      building.errors.add(:base, 'Predecessors changed while you were editing. Reload the building before saving.')
                      next false
                    end
                    building.update(params.except(:predecessor_revision))
                  end
                else
                  building.update(params)
                end
      BuildAddressHistory.new(building).perform if success
      success
    end
  end
end
