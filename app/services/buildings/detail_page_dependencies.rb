# frozen_string_literal: true

module Buildings
  # Resolves which anonymous Building pages depend on a committed change.
  module DetailPageDependencies
    # Building, locality, and map changes can affect neighboring pages and transitions.
    def self.expire_all
      ActiveRecord.after_all_transactions_commit { DetailPageCache.expire_all }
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
          narratives = person.narratives.scope.reorder(nil).select(:id)
          ids = Building.joins(:narratives).where(narratives: { id: narratives }).distinct.ids
          DetailPageCache.expire_records(ids)
        end
      end
    end

    # Rich-text writes touch their building. Review touches also change nearby
    # markers and the visibility of residents and transition links.
    # @param building [Building] The touched building.
    def self.building_touched(building)
      building.saved_change_to_reviewed_at? ? expire_all : expire_buildings(building.id)
    end
  end
end
