# frozen_string_literal: true

module Buildings
  module Update
    def self.run(building, params)
      success = if params.key?(:predecessor_groups_attributes)
                  building.with_lock('FOR NO KEY UPDATE') { building.update(params) }
                else
                  building.update(params)
                end
      BuildAddressHistory.new(building).perform if success
      success
    end
  end
end
