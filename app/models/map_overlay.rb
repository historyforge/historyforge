# == Schema Information
#
# Table name: map_overlays
#
#  id            :integer          not null, primary key
#  name          :string
#  year_depicted :integer
#  url           :string
#  active        :boolean
#  position      :integer
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  locality_id   :integer
#  layers_param  :string
#
# Indexes
#
#  index_map_overlays_on_locality_id  (locality_id)
#

# frozen_string_literal: true

class MapOverlay < ApplicationRecord
  acts_as_list
  has_and_belongs_to_many :localities
  has_many :annotations, dependent: :restrict_with_error
  accepts_nested_attributes_for :annotations, reject_if: proc { |p| p['annotation_text'].blank? }
  default_scope -> { order(:year_depicted) }

  after_save -> { Buildings::DetailPageDependencies.expire_all }
  after_destroy -> { Buildings::DetailPageDependencies.expire_all }

  # @param locality_id [Integer, nil] Limit overlays to the selected locality, or include all active overlays.
  scope :visible_on_map, ->(locality_id) do
    overlays = where(active: true).order(:position)
    locality_id ? overlays.joins(:localities).where(localities: { id: locality_id }).distinct : overlays
  end

  def can_delete?
    annotations.count == 0
  end

  def self.input_field_options
    order(:position).map { |item| [item.name, item.id] }
  end
end
