# frozen_string_literal: true

module Media
  extend ActiveSupport::Concern
  included do
    include Flaggable
    include Moderation
    include Versioning

    expire_building_link = ->(_asset, building) { Buildings::DetailPageDependencies.expire_buildings(building.id) }
    has_and_belongs_to_many :buildings, after_add: expire_building_link, after_remove: expire_building_link
    expire_person_link = ->(_asset, person) { People::DetailPageDependencies.expire_people(person.id) }
    has_and_belongs_to_many :people, after_add: expire_person_link, after_remove: expire_person_link

    after_save -> { DetailPages::SharedDependencies.media_changed(self) }
    after_touch -> { DetailPages::SharedDependencies.media_changed(self) }
    before_destroy -> { DetailPages::SharedDependencies.media_destroying(self) }, prepend: true

    alias_attribute :title, :caption
    alias_attribute :name, :caption

    before_save :generate_searchable_text

    scope :full_text_search, ->(query) { MediaSearch.for_public.full_text(self, query) }
    scope :unreviewed_only, ->(val) { val == '1' ? unreviewed : self }

    # @return [Array<String>] Media filters, excluding the legacy photograph link and internal search text.
    def self.ransackable_attributes(auth_object = nil)
      super - %w[building_id searchable_text]
    end

    def self.ransackable_scopes(_auth_object=nil)
      %i[full_text_search unreviewed_only]
    end

    def self.ransackable_scopes_skip_sanitize_args
      %i[full_text_search]
    end
  end

  def full_caption
    items = [caption]
    items << date_text if date_text?
    items.compact.join(' ')
  end

  def process
    # implemented by interested subclasses
  end

  # Stores asset text and person names. Searches match building text through readable associations.
  def generate_searchable_text
    self.searchable_text = [
      caption,
      location,
      notes,
      *people.map(&:name),
      *people.flat_map { _1.variant_names.map(&:name) }
    ].join(' | ')
  end
end
