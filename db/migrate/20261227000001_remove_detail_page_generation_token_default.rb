# frozen_string_literal: true

# Installations that already ran the original migration still have the
# database UUID default. Dropping it leaves existing tokens and deadlines intact.
class RemoveDetailPageGenerationTokenDefault < ActiveRecord::Migration[8.1]
  def up
    change_column_default :detail_page_generations, :token, nil
  end

  def down
    raise ActiveRecord::IrreversibleMigration, 'The original UUID function is unavailable on some installations.'
  end
end
