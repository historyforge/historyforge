# frozen_string_literal: true

class AddSearchCriteriaToBulkUpdates < ActiveRecord::Migration[8.1]
  def change
    add_column :bulk_updates, :search_criteria, :jsonb
  end
end
