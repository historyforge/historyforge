# frozen_string_literal: true

class RetireCensusSummariesVisibilitySetting < ActiveRecord::Migration[8.1]
  def up
    setting = Setting.find_by(key: 'census_summaries_enabled')
    return unless setting

    group = setting.group
    setting.destroy!
    group.destroy! if group && !group.settings.exists?
    Setting.expire_cache
  end

  def down
    Setting.add_census_summaries_setting
  end
end
