# frozen_string_literal: true

# Census appearances are self-targeting. Extend the destination constraint
# when adding sources such as alternate names that lead to a different record.
class CreateSearchDocuments < ActiveRecord::Migration[8.1]
  def change
    create_table :search_documents, primary_key: %i[source_type source_id] do |t|
      t.text :source_type, null: false
      t.bigint :source_id, null: false
      t.text :result_type, null: false
      t.bigint :result_id, null: false
      t.tsvector :search_vector, null: false, index: { using: :gin }

      t.check_constraint "btrim(source_type) <> ''", name: 'search_documents_source_type_present'
      t.check_constraint 'source_type = result_type AND source_id = result_id', name: 'search_documents_destination'
      t.index %i[result_type result_id]
    end
  end
end
