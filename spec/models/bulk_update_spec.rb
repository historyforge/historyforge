# == Schema Information
#
# Table name: bulk_updates
#
#  id              :bigint           not null, primary key
#  year            :integer
#  field           :string
#  value_from      :string
#  value_to        :string
#  user_id         :bigint           not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  search_criteria :jsonb
#  jurisdiction    :string           default("us"), not null
#
# Indexes
#
#  index_bulk_updates_on_jurisdiction_and_year  (jurisdiction,year)
#  index_bulk_updates_on_user_id                (user_id)
#

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe BulkUpdate, :versioning do
  it 'rolls back record changes, versions, and audit links when a later record is invalid' do
    first = create(:census1920_record, last_name: 'Smith')
    second = create(:census1920_record, last_name: 'Smith')
    excluded = create(:census1920_record, last_name: 'Jones')
    different_value = create(:census1920_record, last_name: 'Smith', family_id: '9')
    second.update_column(:occupation, nil)
    update = described_class.create!(user: create(:administrator), year: 1920,
                                     field: 'family_id', value_from: '1', value_to: '2',
                                     search_criteria: { s: { last_name_eq: 'Smith' } })
    target_ids = update.targets(creator_scope: :all).order(:id).ids
    expect(target_ids).to eq([first.id, second.id])
    version_ids = [first, second].map { |record| record.versions.ids }

    update.with_lock do
      targets = update.targets(creator_scope: :all).order(:id).lock.to_a

      expect { update.perform(targets) }.to raise_error(ActiveRecord::RecordInvalid) do |error|
        expect(error.record).to eq(second)
        expect(error.record.errors.added?(:occupation, :blank)).to be(true)
      end
    end

    expect([first, second, excluded, different_value].map { |record| record.reload.family_id }).to eq(%w[1 1 1 9])
    expect([first, second].map { |record| record.versions.ids }).to eq(version_ids)
    expect(update.records.reload).to be_empty
  end
end
