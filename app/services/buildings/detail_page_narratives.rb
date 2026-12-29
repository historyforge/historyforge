# frozen_string_literal: true

module Buildings
  # Prepare only the narratives displayed on the Building HTML page.
  class DetailPageNarratives
    Entry = Data.define(:narrative, :people)

    # @param narratives [Array<Narrative>] Authorized records in display order.
    # @param ability [Ability] The reader's permissions for linked people.
    # @return [Array<Entry>] Each narrative with its readable people, including
    #   an empty list when no links are visible. MediaDisplay sorts the links.
    def self.call(narratives:, ability:)
      return [] if narratives.empty?

      ActiveRecord::Associations::Preloader.new(
        records: narratives, associations: %i[rich_text_story rich_text_sources]
      ).call
      people = Person.accessible_by(ability)
                     .joins('INNER JOIN narratives_people ON narratives_people.person_id = people.id')
                     .where(narratives_people: { narrative_id: narratives.map(&:id) })
                     .select(:id, *Person::PRIMARY_NAME_ATTRIBUTES, 'narratives_people.narrative_id')
                     .readonly.group_by(&:narrative_id)

      narratives.map { |narrative| Entry.new(narrative, people.fetch(narrative.id, [])) }
    end
  end
end
