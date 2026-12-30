# frozen_string_literal: true

# Internal index maintained by GlobalSearch::DocumentWriter and GlobalSearch::Maintenance.
# Raw rows can include unpublished evidence. Apply public scopes before matching or counting.
class SearchDocument < ApplicationRecord
  self.primary_key = %i[source_type source_id]

  # @return [ActiveRecord::Relation] Name and address evidence for buildings
  #   readable by an anonymous visitor in the current database snapshot.
  scope :public_buildings, lambda {
    where(result_type: 'building', result_id: Building.accessible_by(Ability.new(nil), :read).select(:id))
  }
end
