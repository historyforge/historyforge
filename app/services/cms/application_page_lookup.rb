# frozen_string_literal: true

module Cms
  # Caches controller/action lookups, including actions without a CMS page.
  module ApplicationPageLookup
    class << self
      # @return [Cms::Page, nil] A freshly loaded page for the normalized action.
      def find(controller, action)
        scope = Page.where(controller:, action:)
        return scope.take unless SiteLookupCache.directory

        page_id = SiteLookupCache.fetch(key(controller, action)) { page_ids(scope) }.first
        scope.find_by(id: page_id) || scope.take if page_id
      end

      def refresh(controller, action)
        return if controller.blank? || action.blank?

        SiteLookupCache.refresh(key(controller, action)) do
          page_ids(Page.where(controller:, action:))
        end
      end

      private

      def key(controller, action)
        ['cms-application-page', controller, action]
      end

      def page_ids(scope)
        scope.limit(1).pluck(:id)
      end
    end
  end
end
