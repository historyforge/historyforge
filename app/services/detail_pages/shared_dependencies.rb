# frozen_string_literal: true

module DetailPages
  # Routes changes in shared data to the anonymous pages that depend on it.
  module SharedDependencies
    # @param record [CensusRecord] The saved, touched, or destroyed row, with dirty state intact.
    def self.census_changed(record)
      CensusRecords::DetailPageDependencies.census_changed(record)
      People::DetailPageDependencies.census_changed(record)
      Buildings::DetailPageDependencies.census_changed(record)
    end

    # @param setting [Setting] A saved or destroyed settings row. Expire layouts
    #   that use a changed publication, navigation, or analytics value.
    def self.setting_changed(setting)
      return unless setting.destroyed? || setting.saved_changes.keys.intersect?(%w[key value input_type])

      keys = setting.destroyed? ? [setting.key_in_database] : [setting.key_before_last_save, setting.key]
      return unless PublicSettings::KEYS.intersect?(keys)

      CensusRecords::DetailPageDependencies.expire_all_after_commit
      People::DetailPageDependencies.expire_all
      Buildings::DetailPageDependencies.expire_all
    end

    # @param asset [Photograph, Audio, Video, Narrative] A saved or touched media item.
    def self.media_changed(asset)
      People::DetailPageDependencies.media_changed(asset)
      Buildings::DetailPageDependencies.associated_record_changed(asset)
    end

    # Join rows have already been cleared when the destroy callback runs.
    def self.media_destroyed
      People::DetailPageDependencies.expire_all
      Buildings::DetailPageDependencies.expire_all
    end
  end
end
