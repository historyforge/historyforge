# frozen_string_literal: true

# Retire the self-only rule once PostgreSQL has checked the replacement.
class ValidatePersonSearchDestination < ActiveRecord::Migration[8.1]
  def up
    validate_check_constraint :search_documents, name: 'search_documents_destination_v2'
    remove_check_constraint :search_documents, name: 'search_documents_destination'
  end

  # Drain Person writers first. Remove only the derived documents that the
  # previous application version cannot maintain.
  def down
    documents = Class.new(ActiveRecord::Base) { self.table_name = 'search_documents' }
    documents.where(source_type: %w[person person_name]).delete_all
    add_check_constraint :search_documents, 'source_type = result_type AND source_id = result_id',
                         name: 'search_documents_destination', validate: false
  end
end
