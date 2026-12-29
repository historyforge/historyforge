# frozen_string_literal: true

module DetailPages
  # Routes changes in shared data to the anonymous pages that depend on it.
  module SharedDependencies
    ADDRESS_FIELDS = %w[building_id house_number prefix name suffix city year].freeze

    # @param record [CensusRecord] The saved, touched, or destroyed row, with dirty state intact.
    def self.census_changed(record)
      CensusRecords::DetailPageDependencies.census_changed(record)
      People::DetailPageDependencies.census_changed(record)
      Buildings::DetailPageDependencies.census_changed(record)
    end

    # @param setting [Setting] A saved or destroyed settings row. Expire layouts
    #   that use a changed publication, navigation, or analytics value.
    def self.setting_changed(setting)
      return unless setting.destroyed? || setting.saved_changes.keys.intersect?(%w[key value input_type])

      keys = setting.destroyed? ? [setting.key_in_database] : [setting.key_before_last_save, setting.key]
      return unless PublicSettings::KEYS.intersect?(keys)

      CensusRecords::DetailPageDependencies.expire_all_after_commit
      People::DetailPageDependencies.expire_all
      Buildings::DetailPageDependencies.expire_all
    end

    # @param asset [Photograph, Audio, Video, Narrative] A saved or touched media item.
    def self.media_changed(asset)
      People::DetailPageDependencies.media_changed(asset)
      Buildings::DetailPageDependencies.associated_record_changed(asset)
    end

    # Person pages display building addresses in narratives. Census appearances
    # display the street address recorded by the census taker.
    def self.address_changed(address)
      marker_changed = address.destroyed? || address.saved_changes.keys.intersect?(ADDRESS_FIELDS)
      unless marker_changed || address.saved_change_to_is_primary?
        # Only the owner's structured data contains the primary postal code.
        if address.saved_change_to_postal_code? && address.is_primary?
          Buildings::DetailPageDependencies.expire_buildings(address.building_id)
        end
        return
      end

      ids = if address.destroyed?
              [address.building_id_in_database]
            else
              [address.building_id_before_last_save, address.building_id]
            end.compact.uniq
      Buildings::DetailPageDependencies.address_changed(ids, marker_changed:)
      People::DetailPageDependencies.expire_building_narratives(ids) if marker_changed
    end

    # Building addresses compare Place with both Locality names. Census
    # and People pages use the short name for their labels.
    def self.locality_updated(locality)
      if locality.saved_change_to_short_name?
        CensusRecords::DetailPageDependencies.expire_linked(:locality_id, [locality.id])
        People::DetailPageDependencies.locality_changed(locality.id)
      end
      if locality.saved_change_to_name? || locality.saved_change_to_short_name?
        Buildings::DetailPageDependencies.locality_changed(locality.id)
      end
    end

    # Review changes affect Census links and Person pages that show the building.
    def self.building_updated(building)
      People::DetailPageDependencies.building_review_changed(building.id) if building.saved_change_to_reviewed_at?
      if building.saved_change_to_name? || building.saved_change_to_reviewed_at?
        CensusRecords::DetailPageDependencies.expire_linked(:building_id, [building.id])
      end
    end

    # Snapshot links under the history lock before Rails nullifies associations.
    def self.building_destroying(building)
      return unless building.persisted?

      Buildings::DetailPageDependencies.building_destroying(building)
      People::DetailPageDependencies.building_destroying(building)
    end

    # Capture narrative and resident links before dependent bulk SQL clears them.
    def self.person_destroying(person)
      return unless person.persisted?

      Buildings::DetailPageDependencies.person_destroying(person)
      People::DetailPageDependencies.expire_people(person.id)
      building_ids = []
      CensusRegistry.all.each do |definition|
        definition.model.reviewed.where(person_id: person.id).find_each do |row|
          building_ids << row.building_id
          People::DetailPageDependencies.census_linked(row)
        end
      end
      Buildings::DetailPageDependencies.expire_resident_buildings(*building_ids)
    end

    # Capture both sets of IDs before Rails deletes the join rows.
    def self.media_destroying(asset)
      return unless asset.persisted?

      People::DetailPageDependencies.expire_people(*asset.people.scope.ids)
      Buildings::DetailPageDependencies.expire_buildings(*asset.buildings.scope.ids)
    end
  end
end
