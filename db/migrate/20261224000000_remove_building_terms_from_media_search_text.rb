# frozen_string_literal: true

# Rebuilds shared search text without terms that depend on the reader's access.
class RemoveBuildingTermsFromMediaSearchText < ActiveRecord::Migration[8.1]
  def up
    [Photograph, Audio, Video].each do |model|
      regenerate(model.unscoped.preload(people: :names))
    end
    regenerate(Narrative.unscoped.preload(:rich_text_story, :rich_text_sources, people: :names))
  end

  def down
    raise ActiveRecord::IrreversibleMigration,
          'Restoring building terms requires reindexing current links with the old code.'
  end

  private

  # Every row is rebuilt from the source fields, including rows whose legacy
  # search text still contains buildings that are no longer linked.
  def regenerate(records)
    records.lock.find_each do |record|
      search_text = record.generate_searchable_text
      unless record.update_columns(searchable_text: search_text)
        message = "Could not rebuild search text for #{record.class.name} #{record.id}"
        raise ActiveRecord::RecordNotSaved.new(message, record)
      end
    end
  end
end
