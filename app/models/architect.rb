# == Schema Information
#
# Table name: architects
#
#  id         :integer          not null, primary key
#  name       :string           not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#

# frozen_string_literal: true

class Architect < ApplicationRecord
  expire_building_link = ->(_architect, building) { Buildings::DetailPageDependencies.expire_buildings(building.id) }
  has_and_belongs_to_many :buildings, after_add: expire_building_link, after_remove: expire_building_link
  after_save -> { Buildings::DetailPageDependencies.associated_record_changed(self) }
  validates :name, presence: true, length: { maximum: 255 }
  before_destroy :check_for_buildings

  # @return [Boolean] Whether the architect has no building links blocking deletion.
  def can_destroy?
    buildings.blank?
  end

  private

  def check_for_buildings
    throw(:abort) unless can_destroy?
  end
end
