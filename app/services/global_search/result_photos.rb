# frozen_string_literal: true

module GlobalSearch
  # Select readable thumbnails only for the current page.
  module ResultPhotos
    GALLERY_COLUMNS = {
      people: 'DISTINCT ON (people.id) people.id AS owner_id, photographs.id',
      buildings: 'DISTINCT ON (buildings.id) buildings.id AS owner_id, photographs.id'
    }.freeze
    private_constant :GALLERY_COLUMNS

    # @param hits [Array<Search::Hit>] Authorized search results.
    # @param ability [Ability] Same permissions used for photograph hits.
    # @return [Hash{ApplicationRecord => Photograph}] Records with a readable image.
    def self.call(hits, ability)
      records = hits.map(&:record)
      photos = records.grep(Photograph).index_by(&:itself)
      add_gallery_photos(photos, records.grep(Person), :people, ability)
      add_gallery_photos(photos, records.grep(Building), :buildings, ability)
      photos
    end

    # Select the first gallery entry per owner before preloading attachments.
    # A photograph can be the first entry for several owners on the same page.
    def self.add_gallery_photos(photos, owners, association, ability)
      return if owners.empty?

      by_id = owners.index_by(&:id)
      Photograph.accessible_by(ability, :read)
                .joins(association, :file_attachment).where(association => { id: by_id.keys })
                .select(GALLERY_COLUMNS.fetch(association))
                .order(association => { id: :asc }).in_chronological_order.each do |photo|
        photos[by_id.fetch(photo.owner_id)] = photo
      end
    end
    private_class_method :add_gallery_photos
  end
end
