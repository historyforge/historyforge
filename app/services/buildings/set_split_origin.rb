# frozen_string_literal: true

module Buildings
  module SetSplitOrigin
    def self.call(building, parent_id:, year:)
      if parent_id.present? && !Integer(parent_id.to_s, 10, exception: false)
        building.errors.add(:parent, 'must be a valid building')
        raise ActiveRecord::RecordInvalid, building
      end

      # A standalone legacy year may still be useful even when its parent is unknown.
      return if parent_id.blank? && building.parent_id.nil?

      building.assign_attributes(parent_id: parent_id.presence, hive_year: parent_id.present? ? year : nil)
    end
  end
end
