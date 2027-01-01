# frozen_string_literal: true

module GlobalSearch
  # Apply the picker's locality to public destinations, including results
  # found through a historical address or alternate spelling.
  class LocalityScope
    def initialize(locality_id)
      @locality_id = locality_id
    end

    # @param records [ActiveRecord::Relation] Public destinations of one type.
    # @return [ActiveRecord::Relation] Local destinations, without duplicating shared photographs.
    def restrict(records)
      case records.model.name
      when 'Person' then records.joins(:localities).where(localities_people: { locality_id: @locality_id })
      when 'Photograph' then photographs(records)
      else records.where(locality_id: @locality_id)
      end
    end

    private

    # Photographs have no locality of their own. Only public associations
    # establish a locality, even when the visitor can review drafts.
    def photographs(records)
      guest = Ability.new(nil)
      people = restrict(Person.accessible_by(guest, :read))
      buildings = restrict(Building.accessible_by(guest, :read))
      portraits = Photograph.joins(:people).merge(people).select(:id)
      places = Photograph.joins(:buildings).merge(buildings).select(:id)
      records.where(id: portraits).or(records.where(id: places))
    end
  end
end
