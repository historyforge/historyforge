# == Schema Information
#
# Table name: narratives
#
#  id             :bigint           not null, primary key
#  created_by_id  :bigint           not null
#  reviewed_by_id :bigint
#  reviewed_at    :datetime
#  weight         :integer          default(0)
#  source         :string
#  notes          :text
#  date_type      :integer
#  date_text      :string
#  date_start     :date
#  date_end       :date
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#
# Indexes
#
#  index_narratives_on_created_by_id   (created_by_id)
#  index_narratives_on_reviewed_by_id  (reviewed_by_id)
#
class Narrative < ApplicationRecord
  include PgSearch::Model
  include Flaggable
  include Moderation
  include Versioning
  include MediaDateBehavior

  expire_building_link = lambda do |_narrative, building|
    People::DetailPageDependencies.expire_all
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
  after_destroy -> { DetailPages::SharedDependencies.media_destroyed }

  has_rich_text :story
  has_rich_text :sources
  validates :story, :sources, presence: true

  default_scope -> { order(:weight, :id) }
  scope :with_attached_file, -> { with_all_rich_text }
  scope :unreviewed_only, ->(val) { val == "1" ? unreviewed : self }
  scope :name_cont, ->(name) do
    pattern = "%#{sanitize_sql_like(name)}%"
    people_matches = joins(people: :names).where('person_names.searchable_name ILIKE ?', pattern)
    building_matches = joins(:buildings).where('buildings.name ILIKE ?', pattern)
    where(id: people_matches.reorder(nil).select(:id)).or(where(id: building_matches.reorder(nil).select(:id)))
  end
  pg_search_scope :full_text_search,
                  against: :searchable_text,
                  using: {
                    tsearch: { prefix: true },
                  }

  before_save :generate_searchable_text

  def self.ransackable_scopes(_auth_object = nil)
    %i[unreviewed_only full_text_search name_cont]
  end

  def process = nil

  def generate_searchable_text
    self.searchable_text = [
      story&.to_plain_text.strip,
      sources&.to_plain_text.strip,
      date_text,
      notes,
      *people.map(&:name),
      *people.flat_map { _1.variant_names.map(&:name) },
      *buildings.map(&:name),
      *buildings.flat_map { _1.addresses.map(&:address) },
    ].join(" | ")
  end
end
