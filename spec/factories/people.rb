# == Schema Information
#
# Table name: people
#
#  id                      :integer          not null, primary key
#  created_at              :datetime         not null
#  updated_at              :datetime         not null
#  last_name               :string
#  first_name              :string
#  middle_name             :string
#  sex                     :string(12)
#  race                    :string
#  name_prefix             :string
#  name_suffix             :string
#  searchable_name         :text
#  birth_year              :integer
#  is_birth_year_estimated :boolean          default(TRUE)
#  pob                     :string
#  is_pob_estimated        :boolean          default(TRUE)
#  notes                   :text
#  description             :text
#  sortable_name           :string
#  death_year              :integer
#  is_death_year_estimated :boolean          default(FALSE)
#  ever_enslaved           :boolean          default(FALSE)
#  created_by_id           :bigint
#
# Indexes
#
#  index_people_on_created_by_id  (created_by_id)
#  people_name_trgm               (searchable_name gist_trgm_ops) USING gist
#

# frozen_string_literal: true

FactoryBot.define do
  factory(:person) do
    sequence(:first_name) { |n| "First#{n}" }
    sequence(:last_name) { |n| "Last#{n}" }
    sex { 'M' }
    race { 'W' }
  end
end
