# frozen_string_literal: true

# Match Ransack's case-insensitive prefix predicate and keep the original
# spelling in the same index for DISTINCT name suggestions.
class IndexPersonNamesOnAutocompletePrefixes < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  COLUMNS = %i[first_name middle_name last_name].freeze

  def up
    COLUMNS.each do |column|
      add_index :person_names, "lower(#{column}) text_pattern_ops, #{column}",
                name: "index_person_names_on_#{column}_prefix", algorithm: :concurrently
    end
  end

  def down
    COLUMNS.reverse_each do |column|
      remove_index :person_names, name: "index_person_names_on_#{column}_prefix", algorithm: :concurrently
    end
  end
end
