# frozen_string_literal: true

module People
  # Invalidates anonymous Person pages after the data they render commits.
  module DetailPageDependencies
    HOUSEHOLD_FIELDS = %w[locality_id family_id enum_dist building_id dwelling_number].freeze

    # @param person [Person] The saved or destroyed record. Household summaries can use a peer's name or sex.
    def self.person_changed(person)
      if person.destroyed? || (!person.previously_new_record? && person.saved_changes.keys.intersect?([*Person::PRIMARY_NAME_ATTRIBUTES, 'sex']))
        expire_all
      else
        expire_people(person.id)
      end
    end

    # @param id [Integer, nil] A Person whose name, media links, or callback-free data changed.
    def self.expire_people(*ids)
      ActiveRecord.after_all_transactions_commit { DetailPageCache.expire_records(ids) }
    end

    # Shared layout, building links, or a dependency with no safe narrow scope changed.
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

      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate do
          states.each do |state|
            next if state['family_id'].blank? || state['locality_id'].blank?

            readers = CensusRecords::FindFamilyMembers.readers_of(model:, attributes: state)
            person_ids.concat(readers.where.not(person_id: nil).distinct.pluck(:person_id))
          end
          DetailPageCache.expire_records(person_ids)
        end
      end
    end

    # Resolve associations after commit so updates include people attached concurrently.
    # @param asset [Photograph, Audio, Video, Narrative] The saved or touched item.
    def self.media_changed(asset)
      ActiveRecord.after_all_transactions_commit do
        DetailPageCache.invalidate { DetailPageCache.expire_records(asset.people.scope.ids) }
      end
    end
  end
end
