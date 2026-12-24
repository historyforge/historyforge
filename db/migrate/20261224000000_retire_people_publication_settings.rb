# frozen_string_literal: true

class RetirePeoplePublicationSettings < ActiveRecord::Migration[8.1]
  def up
    return if Setting.where(key: %w[people_public people_private]).delete_all.zero?

    group = SettingsGroup.find_by(name: 'All People')
    group.destroy! if group && !group.settings.exists?
    expire_public_documents
  end

  def down
    Setting.add 'people_public', type: :boolean, value: '1', group: 'All People', name: 'Enabled Public',
                                hint: 'The people pages are available to the public for search.'
    Setting.add 'people_private', type: :boolean, value: '1', group: 'All People', name: 'Enabled Private',
                                 hint: 'Logged-in users can access the People pages.'
    expire_public_documents
  end

  private

  # The migration bypasses settings callbacks on delete. Retire the old
  # settings snapshot and cached menus and links once the change commits.
  def expire_public_documents
    Setting.expire_cache
    CensusRecords::DetailPageDependencies.expire_all_after_commit
    People::DetailPageDependencies.expire_all
    Buildings::DetailPageDependencies.expire_all
  end
end
