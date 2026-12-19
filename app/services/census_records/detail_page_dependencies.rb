# frozen_string_literal: true

module CensusRecords
  # Resolves the reverse dependencies of the anonymous Census detail document.
  module DetailPageDependencies
    HOUSEHOLD_FIELDS = %w[locality_id family_id enum_dist building_id dwelling_number].freeze
    PEER_FIELDS = (HOUSEHOLD_FIELDS + %w[
      reviewed_at ward page_number page_side line_number
      first_name middle_name last_name name_prefix name_suffix sex age age_months relation_to_head occupation
    ]).freeze
    CMS_LAYOUT = { controller: 'CensusRecords::MainController', action: 'show' }.freeze
    HEADER_SETTINGS = (CensusYears::YEARS.map { |year| "enabled_public_#{year}" } +
      %w[people_public document_page_title google_analytics]).freeze

    class << self
      # Registers an after-commit callback for each successful save, touch or destroy.
      # Snapshot both sides here so repeated saves in one transaction cannot
      # lose the original household when Active Record replaces saved_changes.
      # @param record [CensusRecord] The row just saved, touched or destroyed.
      def census_changed(record)
        year = record.year
        id = record.id
        household_states = peer_states(record)
        ActiveRecord.after_all_transactions_commit do
          model = CensusYears.class_for(year)
          ids = household_states.flat_map { |state| FindFamilyMembers.readers_of(model:, attributes: state).ids }
          DetailPageCache.expire_records(year:, ids: (ids << id).uniq)
        end
      end

      # Expires pages that use a linked row's current display data. The IDs
      # are queried after commit, so concurrently attached rows are included.
      # @param foreign_key [Symbol] Either :building_id or :locality_id.
      # @param target_ids [Array<Integer, nil>] Previous and current targets.
      def expire_linked(foreign_key, target_ids)
        ids = target_ids.compact.uniq
        return if ids.empty?

        ActiveRecord.after_all_transactions_commit do
          CensusYears.each do |year|
            CensusYears.class_for(year).reviewed.where(foreign_key => ids).in_batches do |batch|
              DetailPageCache.expire_records(year:, ids: batch.ids)
            end
          end
        end
      end

      # Each enabled public year appears in every public document's Data menu.
      # @param setting [Setting] A saved or destroyed settings row.
      def setting_changed(setting)
        return unless setting.destroyed? || setting.saved_changes.keys.intersect?(%w[key value input_type])
        keys = setting.destroyed? ? [setting.key_in_database] : [setting.key_before_last_save, setting.key]
        return unless HEADER_SETTINGS.intersect?(keys)

        expire_all_after_commit
      end

      # @param lookups [Array<Array(String, String)>] Previous and current CMS controller/action pairs.
      def cms_layout_changed(lookups)
        expire_all_after_commit if lookups.include?(CMS_LAYOUT.values)
      end

      # @param page_ids [Array<Integer, nil>] Previous and current parent pages of a widget.
      def cms_widgets_changed(page_ids)
        ids = page_ids.compact.uniq
        ActiveRecord.after_all_transactions_commit do
          DetailPageCache.expire_all if Cms::Page.where(id: ids, **CMS_LAYOUT).exists?
        end
      end

      # Used when a shared part of the document changes.
      def expire_all_after_commit
        ActiveRecord.after_all_transactions_commit { DetailPageCache.expire_all }
      end

      private

      def peer_states(record)
        created = record.saved_change_to_id?(from: nil)
        return [] unless record.destroyed? || created || record.saved_changes.keys.intersect?(PEER_FIELDS)

        fields = [*HOUSEHOLD_FIELDS, 'reviewed_at'].select { |field| record.has_attribute?(field) }
        if record.destroyed?
          persisted = fields.index_with { |field| record.attribute_in_database(field) }
          return persisted['reviewed_at'].present? ? [persisted] : []
        end

        current = record.attributes.slice(*fields)
        return record.reviewed? ? [current] : [] if created

        previous = current.merge(record.saved_changes.slice(*current.keys).transform_values(&:first))
        [previous, current].select { |state| state['reviewed_at'].present? }.uniq { |state| state.except('reviewed_at') }
      end
    end
  end
end
