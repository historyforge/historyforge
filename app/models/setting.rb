# == Schema Information
#
# Table name: settings
#
#  id                :integer          not null, primary key
#  key               :string
#  name              :string
#  hint              :string
#  input_type        :string
#  group             :string
#  value             :text
#  created_at        :datetime         not null
#  updated_at        :datetime         not null
#  settings_group_id :integer
#
# Indexes
#
#  index_settings_on_settings_group_id  (settings_group_id)
#

# frozen_string_literal: true

class Setting < ApplicationRecord
  CACHE_KEY = 'settings'

  # Keep legacy People values available to older releases without exposing
  # them in the administrator's settings menu or accepting stale form edits.
  scope :editable, -> { where.not(name: 'Test mode').where.not(key: %w[people_public people_private]) }

  belongs_to :group, class_name: 'SettingsGroup', foreign_key: :settings_group_id, inverse_of: :settings
  delegate :name, to: :group, prefix: true
  after_commit -> { self.class.expire_cache }, on: %i[create update destroy]
  after_save -> { DetailPages::SharedDependencies.setting_changed(self) }
  after_destroy -> { DetailPages::SharedDependencies.setting_changed(self) }

  class << self
    # Clears the active snapshot and expires the cache once any open transaction
    # commits. Bulk writes must call this because they bypass model callbacks.
    def expire_cache
      unload
      ActiveRecord.after_all_transactions_commit do
        if SiteLookupCache.directory
          SiteLookupCache.expire(CACHE_KEY, restricted: true)
        else
          Rails.cache.delete(CACHE_KEY)
        end
      end
    end

    def loaded?
      !Current.settings.nil?
    end

    # Loads typed values once for this request or command.
    def load
      Current.settings = if SiteLookupCache.directory
        SiteLookupCache.fetch(CACHE_KEY, restricted: true) { load_values }
      else
        Rails.cache.fetch(CACHE_KEY) { load_values }
      end
    end

    def unload
      Current.settings = nil
    end

    def value_of(key)
      return Current.settings[key.to_s] if loaded?
      return unless table_exists?

      find_by(key: key)&.cast_value
    end

    def add(key, type: 'string', group: 'General', value:, name: nil, hint: nil)
      setting = find_or_initialize_by key: key
      return if setting.persisted?

      setting.name = name || key.to_s.humanize.titleize
      setting.input_type = type
      setting.value = value.to_s
      setting.group = SettingsGroup.find_or_create_by(name: group)
      setting.hint = hint
      setting.save
    end

    def can_add_buildings?(year)
      value_of "add_buildings_#{year}"
    end

    def can_view_public?(year)
      value_of "enabled_public_#{year}"
    end

    def can_view_private?(year)
      value_of "enabled_private_#{year}"
    end

    # Used by the migrations that add and retire this setting.
    def add_census_summaries_setting
      add 'census_summaries_enabled', type: :boolean, value: '0', group: 'Census Summaries',
          name: 'Enable Census Summaries',
          hint: 'Show tables and charts that count people in matching census records by a selected field, ' \
                'such as age, birthplace, or occupation. Visitors can view summaries for census years they can already access.'
    end

    private

    def load_values
      all.to_h { |setting| [setting.key, setting.cast_value] }
    end
  end

  def cast_value
    case input_type
    when 'integer'
      value.to_i
    when 'number'
      value.to_f
    when 'boolean'
      value == '1'
    else
      value.presence || nil
    end
  end
end
