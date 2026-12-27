# == Schema Information
#
# Table name: narratives
#
#  id              :bigint           not null, primary key
#  created_by_id   :bigint           not null
#  reviewed_by_id  :bigint
#  reviewed_at     :datetime
#  weight          :integer          default(0)
#  source          :string
#  notes           :text
#  date_type       :integer
#  date_text       :string
#  date_start      :date
#  date_end        :date
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  searchable_text :text
#
# Indexes
#
#  index_narratives_on_created_by_id   (created_by_id)
#  index_narratives_on_reviewed_by_id  (reviewed_by_id)
#
class Narrative < ApplicationRecord
  include Flaggable
  include Moderation
  include Versioning
  include MediaDateBehavior

  expire_building_link = lambda do |narrative, building|
    People::DetailPageDependencies.media_changed(narrative)
    Buildings::DetailPageDependencies.expire_buildings(building.id)
  end
  has_and_belongs_to_many :buildings, after_add: expire_building_link, after_remove: expire_building_link
  expire_person_link = lambda do |narrative, person|
    People::DetailPageDependencies.expire_people(person.id)
    Buildings::DetailPageDependencies.associated_record_changed(narrative)
  end
  has_and_belongs_to_many :people, after_add: expire_person_link, after_remove: expire_person_link

  after_save -> { DetailPages::SharedDependencies.media_changed(self) }
  after_touch -> { DetailPages::SharedDependencies.media_changed(self) }
  before_destroy -> { DetailPages::SharedDependencies.media_destroying(self) }, prepend: true

  has_rich_text :story
  has_rich_text :sources
  validates :story, :sources, presence: true

  default_scope -> { order(:weight, :id) }
  scope :with_attached_file, -> { with_all_rich_text }
  scope :unreviewed_only, ->(val) { val == "1" ? unreviewed : self }
  scope :name_cont, ->(name) { MediaSearch.for_public.names(self, name) }
  scope :full_text_search, ->(query) { MediaSearch.for_public.full_text(self, query) }

  before_save :generate_searchable_text

  def self.ransackable_attributes(auth_object = nil)
    super - %w[searchable_text]
  end

  def self.ransackable_scopes(_auth_object = nil)
    %i[unreviewed_only full_text_search name_cont]
  end

  def self.ransackable_scopes_skip_sanitize_args
    %i[full_text_search name_cont]
  end

  def process = nil

  # Stores narrative text and person names. Searches match building text through readable associations.
  def generate_searchable_text
    self.searchable_text = [
      story.to_plain_text.strip,
      sources.to_plain_text.strip,
      date_text,
      notes,
      *people.map(&:name),
      *people.flat_map { _1.variant_names.map(&:name) },
    ].join(" | ")
  end
end
