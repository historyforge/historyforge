# frozen_string_literal: true

class AddBuildingCombination < ActiveRecord::Migration[8.0]
  def change
    add_reference :buildings, :combined_into, foreign_key: { to_table: :buildings, on_delete: :nullify }
    add_column :buildings, :combined_year, :integer
    add_check_constraint :buildings, 'combined_into_id <> id', name: 'buildings_cannot_combine_into_themselves'
  end
end
