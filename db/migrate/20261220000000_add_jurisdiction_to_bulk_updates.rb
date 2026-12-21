# frozen_string_literal: true

class AddJurisdictionToBulkUpdates < ActiveRecord::Migration[8.1]
  def change
    # All bulk updates created before this migration belong to federal censuses.
    add_column :bulk_updates, :jurisdiction, :string, default: 'us', null: false
    add_index :bulk_updates, %i[jurisdiction year]
  end
end
