# frozen_string_literal: true

# Internal index maintained by GlobalSearch::DocumentWriter and GlobalSearch::Maintenance.
# Raw rows can include unpublished evidence. Use GlobalSearch::Ranking#visible_documents before matching or counting.
class SearchDocument < ApplicationRecord
  self.primary_key = %i[source_type source_id]
end
