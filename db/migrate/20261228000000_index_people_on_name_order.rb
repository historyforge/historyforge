# frozen_string_literal: true

class IndexPeopleOnNameOrder < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    add_index :people, "lower(coalesce(last_name, '')), lower(coalesce(first_name, '')), lower(coalesce(middle_name, '')), id",
              name: :index_people_on_name_order, algorithm: :concurrently
  end

  def down
    remove_index :people, name: :index_people_on_name_order, algorithm: :concurrently
  end
end
