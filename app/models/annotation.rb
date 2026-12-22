# == Schema Information
#
# Table name: annotations
#
#  id              :integer          not null, primary key
#  annotation_text :text
#  map_overlay_id  :integer
#  building_id     :integer
#
# Indexes
#
#  index_annotations_on_building_id                     (building_id)
#  index_annotations_on_building_id_and_map_overlay_id  (building_id,map_overlay_id) UNIQUE
#  index_annotations_on_map_overlay_id                  (map_overlay_id)
#

# frozen_string_literal: true

class Annotation < ApplicationRecord
  belongs_to :map_overlay, optional: false
  belongs_to :building, optional: false
  validates :annotation_text, presence: { message: 'No annotation text.' }
  validates :annotation_text, uniqueness: { scope: %i[map_overlay building], message: 'Duplicate annotations for Map Layer.' }

  after_save -> { Buildings::DetailPageDependencies.expire_buildings(building_id_before_last_save, building_id) }
  after_destroy -> { Buildings::DetailPageDependencies.expire_buildings(building_id_in_database) }

  default_scope -> { joins(:map_overlay).order('map_overlays.year_depicted NULLS LAST') }

  delegate :name, to: :map_overlay, prefix: true
  delegate :name, to: :building, prefix: true

  def annotation_building
    [building_name, '-', annotation_text].compact.join(' ')
  end

  def annotation_layer
    [map_overlay_name, '-', annotation_text].compact.join(' ')
  end

end
