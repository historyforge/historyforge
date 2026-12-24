# frozen_string_literal: true

module People
  # Invalidates anonymous Person pages after the data they render commits.
  module DetailPageDependencies
    HOUSEHOLD_FIELDS = %w[locality_id family_id enum_dist building_id dwelling_number].freeze

    # A peer's name or sex can appear in a household summary.
    # @param person [Person] The saved record.
    def self.person_changed(person)
      expire_people(person.id)
      return if person.previously_new_record?
      return unless person.saved_changes.keys.intersect?([*Person::PRIMARY_NAME_ATTRIBUTES, 'sex'])

      id = person.id
      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate do
          peers = []
          CensusRegistry.all.each do |definition|
            definition.model.reviewed.where(person_id: id).find_each do |row|
              peers.concat(household_reader_ids(row.class, row.attributes.slice(*HOUSEHOLD_FIELDS)))
            end
          end
          DetailPageCache.expire_records(peers.uniq - [id])
        end
      end
    end

    # A review changes links on both Census appearances and narrative cards.
    # Resolve the readers after commit to include newly attached rows.
    def self.building_review_changed(id)
      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate { DetailPageCache.expire_records(resident_ids(building_id: id)) }
      end
      expire_building_narratives([id])
    end

    # Census appearances and biographical summaries use the locality's short name.
    def self.locality_changed(id)
      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate { DetailPageCache.expire_records(resident_ids(locality_id: id)) }
      end
    end

    # Snapshot readers before dependent nullification and removal of join rows.
    def self.building_destroying(building)
      expire_people(*resident_ids(building_id: building.id), *narrative_reader_ids([building.id]))
    end

    def self.expire_building_narratives(ids)
      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate { DetailPageCache.expire_records(narrative_reader_ids(ids)) }
      end
    end

    # @param ids [Array<Integer, nil>] People whose names, media links, or callback-free data changed.
    def self.expire_people(*ids)
      ActiveRecord.after_all_transactions_commit { DetailPageCache.expire_records(ids) }
    end

    # Shared layout or publication settings changed.
    def self.expire_all
      ActiveRecord.after_all_transactions_commit { DetailPageCache.expire_all }
    end

    # Capture both states before saved_changes is replaced. Unreviewed peers can
    # still make the household ambiguous, so include their previous and new states.
    # @param record [CensusRecord] The saved or destroyed row.
    def self.census_changed(record)
      return if !record.destroyed? && record.saved_changes.except('updated_at').empty?

      model = record.class
      previous = record.saved_changes.transform_values(&:first)
      fields = HOUSEHOLD_FIELDS.select { |field| record.has_attribute?(field) }
      current = record.attributes.slice(*fields)
      states = if record.destroyed?
                 [fields.index_with { |field| record.attribute_in_database(field) }]
               else
                 [current, current.merge(previous.slice(*fields))].uniq
               end
      person_ids = record.destroyed? ? [record.person_id_in_database] : [record.person_id, previous['person_id']]

      expire_households(model, states, person_ids)
    end

    # A callback-free link write or a change to the linked person leaves the
    # household lookup unchanged. No dirty tracking is required.
    def self.census_linked(record)
      expire_households(record.class, [record.attributes.slice(*HOUSEHOLD_FIELDS)], [record.person_id])
    end

    # Resolve associations after commit so updates include people attached concurrently.
    # @param asset [Photograph, Audio, Video, Narrative] The saved or touched item.
    def self.media_changed(asset)
      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate { DetailPageCache.expire_records(asset.people.scope.ids) }
      end
    end

    def self.expire_households(model, states, person_ids)
      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate do
          peers = states.flat_map { |state| household_reader_ids(model, state) }
          DetailPageCache.expire_records(person_ids + peers)
        end
      end
    end
    private_class_method :expire_households

    def self.household_reader_ids(model, attributes)
      return [] if attributes['family_id'].blank? || attributes['locality_id'].blank?

      readers = CensusRecords::FindFamilyMembers.readers_of(model:, attributes:)
      readers.where.not(person_id: nil).distinct.pluck(:person_id)
    end
    private_class_method :household_reader_ids

    def self.resident_ids(conditions)
      CensusRegistry.all.flat_map do |definition|
        definition.model.reviewed.where(conditions).where.not(person_id: nil).distinct.pluck(:person_id)
      end
    end
    private_class_method :resident_ids

    def self.narrative_reader_ids(ids)
      narratives = Narrative.joins(:buildings).where(buildings: { id: ids }).reorder(nil).select(:id)
      Person.joins(:narratives).where(narratives: { id: narratives }).distinct.ids
    end
    private_class_method :narrative_reader_ids
  end
end
