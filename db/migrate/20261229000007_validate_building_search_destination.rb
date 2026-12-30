# frozen_string_literal: true

# Retire the previous destination rule only after the replacement is valid.
class ValidateBuildingSearchDestination < ActiveRecord::Migration[8.1]
  def up
    validate_check_constraint :search_documents, name: 'search_documents_destination_v3'
    remove_check_constraint :search_documents, name: 'search_documents_destination_v2'
  end

  # Drain new writers first. Older releases cannot maintain either source.
  def down
    documents = Class.new(ActiveRecord::Base) { self.table_name = 'search_documents' }
    documents.where(source_type: %w[building address]).delete_all
    add_check_constraint :search_documents, <<~SQL.squish, name: 'search_documents_destination_v2', validate: false
      CASE WHEN source_type = 'person_name' THEN result_type = 'person'
           ELSE source_type = result_type AND source_id = result_id END
    SQL
  end
end
