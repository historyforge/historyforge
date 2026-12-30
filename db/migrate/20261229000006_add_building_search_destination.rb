# frozen_string_literal: true

# Release the DDL lock before scanning the index for validation.
class AddBuildingSearchDestination < ActiveRecord::Migration[8.1]
  def up
    add_check_constraint :search_documents, <<~SQL.squish, name: 'search_documents_destination_v3', validate: false
      CASE WHEN source_type = 'person_name' THEN result_type = 'person'
           WHEN source_type = 'address' THEN result_type = 'building'
           ELSE source_type = result_type AND source_id = result_id END
    SQL
  end

  def down
    validate_check_constraint :search_documents, name: 'search_documents_destination_v2'
    remove_check_constraint :search_documents, name: 'search_documents_destination_v3'
  end
end
