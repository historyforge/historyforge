# frozen_string_literal: true

module People
  # Transfers a source Person's evidence to a target and removes the source.
  class Merge
    class SamePerson < StandardError; end

    MERGEABLE_ATTRIBUTES = %i[sex race].freeze

    # @param source [Person] The persisted person to remove.
    # @param target [Person] The persisted person to retain.
    # @return [Person] The reloaded target.
    # @raise [SamePerson] The source and target refer to the same person.
    def self.call(source:, target:)
      new(source:, target:).call
    end

    # @raise [SamePerson] The source and target refer to the same person.
    def self.ensure_distinct!(source:, target:)
      raise SamePerson, "Choose two different people to merge." if source == target
    end

    def call
      self.class.ensure_distinct!(source:, target:)
      Person.transaction(requires_new: true) do
        [source, target].sort_by(&:id).each { |person| person.reload(lock: true) }
        merge_descriptions
        merge_basic_attributes
        merge_associations
        create_audit_log
        source.reload.destroy!
      end
      target.reload
    end

    private

    attr_reader :source, :target

    def initialize(source:, target:)
      @source = source
      @target = target
    end

    def merge_descriptions
      target.description = [target.description, source.description]
        .compact_blank
        .join("\n\n")
      target.save!
    end

    def merge_basic_attributes
      MERGEABLE_ATTRIBUTES.each do |attr|
        target[attr] ||= source[attr]
      end
      target.ever_enslaved = true if source.ever_enslaved?
      if target.pob.blank? && source.pob.present?
        target.pob = source.pob
        target.is_pob_estimated = source.is_pob_estimated
      end
      merge_year(:birth_year, :is_birth_year_estimated)
      merge_year(:death_year, :is_death_year_estimated)
      target.save!
    end

    def merge_year(year, estimated)
      return if source[year].nil?
      return if target[year].present? && (!target[estimated] || source[estimated])

      target[year] = source[year]
      target[estimated] = source[estimated]
    end

    def merge_associations
      merge_names
      merge_census_records
      merge_photographs
      merge_narratives
      merge_audios
      merge_videos
      merge_localities
    end

    def merge_names
      source.names.each do |name|
        next if target.names.any? { |target_name| name.exact_same_name_as?(target_name) }
        attributes = name.attributes.except("id", "person_id", "created_at", "updated_at")
        target.names.create!(attributes.merge("is_primary" => false))
      end
    end

    def merge_census_records
      CensusYears.each do |year|
        CensusRecord.for_year(year)
          .where(person_id: source.id)
          .find_each do |record|
            record.update!(person_id: target.id)
          end
      end
    end

    def merge_photographs
      source.photos.each do |photo|
        photo.people << target unless photo.people.include?(target)
      end
    end

    def merge_narratives
      source.narratives.each do |narrative|
        narrative.people << target unless narrative.people.include?(target)
      end
    end

    def merge_audios
      source.audios.each do |audio|
        audio.people << target unless audio.people.include?(target)
      end
    end

    def merge_videos
      source.videos.each do |video|
        video.people << target unless video.people.include?(target)
      end
    end

    def merge_localities
      target.locality_ids = target.locality_ids | source.locality_ids
    end

    def create_audit_log
      target.audit_logs.create!(
        message: "Merged ##{source.id} - #{source.first_name} #{source.last_name}",
      )
    end
  end
end
