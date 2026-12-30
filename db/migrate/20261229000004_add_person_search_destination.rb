# frozen_string_literal: true

# Keep the original constraint until this one has been validated in a
# separate transaction, so validation can run alongside Census writes.
class AddPersonSearchDestination < ActiveRecord::Migration[8.1]
  def up
    add_check_constraint :search_documents, <<~SQL.squish, name: 'search_documents_destination_v2', validate: false
      CASE WHEN source_type = 'person_name' THEN result_type = 'person'
           ELSE source_type = result_type AND source_id = result_id END
    SQL
  end

  def down
    validate_check_constraint :search_documents, name: 'search_documents_destination'
    remove_check_constraint :search_documents, name: 'search_documents_destination_v2'
  end
end
