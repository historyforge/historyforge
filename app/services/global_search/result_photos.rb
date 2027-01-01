# frozen_string_literal: true

module GlobalSearch
  # Select public thumbnails only for the current page, independently of the
  # signed-in visitor's ability to see unreviewed media.
  module ResultPhotos
    # @param hits [Array<Search::Hit>] Authorized public search results.
    # @return [Hash{ApplicationRecord => Photograph}] Records with a public image.
    def self.call(hits)
      records = hits.map(&:record)
      photos = records.grep(Photograph).index_by(&:itself)
      add_gallery_photos(photos, records.grep(Person), :people)
      add_gallery_photos(photos, records.grep(Building), :buildings)
      photos
    end

    # Select the first gallery entry per owner before preloading attachments.
    # A photograph can be the first entry for several owners on the same page.
    def self.add_gallery_photos(photos, owners, association)
      return if owners.empty?

      by_id = owners.index_by(&:id)
      key = "#{association}.id"
      Photograph.accessible_by(Ability.new(nil), :read)
                .joins(association, :file_attachment).where(association => { id: by_id.keys })
                .select("DISTINCT ON (#{key}) #{key} AS owner_id, photographs.id")
                .order(key).in_chronological_order.each do |photo|
        photos[by_id.fetch(photo.owner_id)] = photo
      end
    end
    private_class_method :add_gallery_photos
  end
end
