# frozen_string_literal: true

module Buildings
  # Resolves which anonymous Building pages depend on a committed change.
  module DetailPageDependencies
    MARKER_FIELDS = %w[name year_earliest year_latest building_types_mask lat lon].freeze

    # Shared layout, locality, and overlay changes can affect every Building page.
    def self.expire_all
      ActiveRecord.after_all_transactions_commit { DetailPageCache.expire_all }
    end

    # A locality rename changes the place in summaries and address history.
    def self.locality_changed(id)
      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate do
          Building.reviewed.where(locality_id: id).in_batches { |batch| DetailPageCache.expire_records(batch.ids) }
        end
      end
    end

    # @param ids [Array<Integer, nil>] Buildings whose own display data changed.
    def self.expire_buildings(*ids)
      ActiveRecord.after_all_transactions_commit { DetailPageCache.expire_records(ids) }
    end

    # @param record [CensusRecord] The saved or destroyed row, including its old building link.
    def self.census_changed(record)
      return if !record.destroyed? && record.saved_changes.except('updated_at').empty?

      ids = record.destroyed? ? [record.building_id_in_database] : [record.building_id_before_last_save, record.building_id]
      expire_resident_buildings(*ids)
    end

    # Residents may appear on their building's page, a split child's page, or
    # the page of the building it combined into. Read the links after commit.
    # @param ids [Array<Integer, nil>] Previous and current buildings of the changed rows.
    def self.expire_resident_buildings(*ids)
      ids = ids.compact.uniq
      return if ids.empty?

      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate do
          source = Building.where(id: ids)
          destinations = Building.where(parent_id: ids).or(Building.where(id: source.select(:combined_into_id)))
          DetailPageCache.expire_records(ids + destinations.ids)
        end
      end
    end

    # Resolve current associations after commit to include concurrent attachments.
    # @param asset [Photograph, Audio, Video, Narrative, Architect] The edited source.
    def self.associated_record_changed(asset)
      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate { DetailPageCache.expire_records(asset.buildings.scope.ids) }
      end
    end

    # Building narratives can display the primary names of linked people.
    # @param person [Person] The updated Person record.
    def self.person_changed(person)
      return unless person.saved_changes.keys.intersect?(Person::PRIMARY_NAME_ATTRIBUTES)

      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate do
          DetailPageCache.expire_records(narrative_building_ids(person))
        end
      end
    end

    # Expires the page and its dependents according to the fields written.
    # @param building [Building] The saved record with its previous attribute values.
    def self.building_changed(building)
      changes = building.saved_changes.keys - %w[created_at updated_at]
      return if changes.empty?

      previously_reviewed = building.reviewed_at_before_last_save
      visibility_changed = previously_reviewed.present? != building.reviewed?
      ids = [building.id]
      if changes.intersect?(BuildingHistory::COLUMNS)
        ids.concat([building.parent_id_before_last_save, building.parent_id,
                    building.combined_into_id_before_last_save, building.combined_into_id])
      end
      positions = if visibility_changed || changes.intersect?(MARKER_FIELDS)
                    [public_position(previously_reviewed, building.lat_before_last_save, building.lon_before_last_save),
                     public_position(building.reviewed_at, building.lat, building.lon)].compact
                  else
                    []
                  end
      # Successor summaries can cite their predecessor by name, even outside
      # the map radius. Address changes are handled by address_changed.
      history_changed = visibility_changed || (building.reviewed? && changes.include?('name'))
      expire_changes(ids, history_sources: history_changed ? [building.id] : [], positions:)
    end

    # Rich-text writes touch their building. A review touch also changes visibility.
    # @param building [Building] The touched building.
    def self.building_touched(building)
      building.saved_change_to_reviewed_at? ? building_changed(building) : expire_buildings(building.id)
    end

    # Snapshot links before dependent destruction nullifies them. The caller holds
    # the history lock, and the row lock preserves the last location until deletion.
    # @param building [Building] The record being destroyed.
    def self.building_destroying(building)
      source = Building.lock.where(id: building.id)
      parent_id, combined_into_id, reviewed_at, lat, lon = source.pick(:parent_id, :combined_into_id, :reviewed_at, :lat, :lon)
      ids = [building.id, parent_id, combined_into_id] + history_dependents([building.id])
      expire_changes(ids, positions: [public_position(reviewed_at, lat, lon)].compact)
    end

    # Capture links while the person is still attached to the narrative.
    def self.person_destroying(person)
      expire_buildings(*narrative_building_ids(person))
    end

    # Address labels appear on history links as well as the owner's page.
    # Primary selection alone does not change the list of addresses on a marker.
    def self.address_changed(ids, marker_changed:)
      expire_changes(ids, history_sources: ids, marker_sources: marker_changed ? ids : [])
    end

    def self.narrative_building_ids(person)
      narratives = person.narratives.scope.reorder(nil).select(:id)
      Building.joins(:narratives).where(narratives: { id: narratives }).distinct.ids
    end

    # Resolve live links after commit. A changed marker may appear in any nearby
    # building's map, regardless of whether that building appears in its own map.
    def self.expire_changes(ids, history_sources: [], marker_sources: [], positions: [])
      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate do
          affected = ids.dup
          unless history_sources.empty?
            affected.concat(Building.where(id: history_sources).pluck(:parent_id, :combined_into_id).flatten)
            affected.concat(history_dependents(history_sources))
          end
          unless marker_sources.empty?
            positions += Building.reviewed.geocoded.where(id: marker_sources).pluck(:lat, :lon)
          end
          positions.uniq.each do |position|
            affected.concat(Building.reviewed.near(position, Building::NEARBY_DISTANCE,
                                                   select_distance: false, select_bearing: false).ids)
          end
          DetailPageCache.expire_records(affected)
        end
      end
    end

    def self.history_dependents(ids)
      Building.where(parent_id: ids).or(Building.where(combined_into_id: ids)).ids
    end

    def self.public_position(reviewed_at, lat, lon)
      [lat, lon] if reviewed_at && lat && lon
    end

    private_class_method :narrative_building_ids, :expire_changes, :history_dependents, :public_position
  end
end
