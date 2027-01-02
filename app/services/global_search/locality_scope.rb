# frozen_string_literal: true

module GlobalSearch
  # Apply the picker's locality to readable destinations, including results
  # found through a historical address or alternate spelling.
  class LocalityScope
    def initialize(locality_id, ability)
      @ability = ability
      @locality_id = locality_id
    end

    # @param records [ActiveRecord::Relation] Readable destinations of one type.
    # @return [ActiveRecord::Relation] Local destinations, without duplicating shared photographs.
    def restrict(records)
      case records.model.name
      when 'Person' then records.joins(:localities).where(localities_people: { locality_id: @locality_id })
      when 'Photograph' then photographs(records)
      else records.where(locality_id: @locality_id)
      end
    end

    private

    # Photographs have no locality of their own. Only readable
    # associations establish a locality.
    def photographs(records)
      people = restrict(Person.accessible_by(@ability, :read))
      buildings = restrict(Building.accessible_by(@ability, :read))
      portraits = Photograph.joins(:people).merge(people).select(:id)
      places = Photograph.joins(:buildings).merge(buildings).select(:id)
      records.where(id: portraits).or(records.where(id: places))
    end
  end
end
