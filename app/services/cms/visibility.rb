# frozen_string_literal: true

module Cms::Visibility
  # A direct request cannot inherit an application controller's permission checks.
  # Application templates and drafts therefore require CMS preview permission.
  # @return [Boolean] Whether the page is eligible for public standalone display.
  def self.public_page?(page)
    page.published? && !page.is_app_page?
  end

  # @param context [ApplicationController, ActionView::Base] Page controller or widget view.
  # @param callback [String, nil] Configured public access predicate, if any.
  # @return [Boolean] An unknown predicate must never grant access.
  def self.allowed?(context, callback)
    return true if callback.blank?

    unless context.respond_to?(callback)
      Rails.logger.error("Unknown CMS access callback #{callback.inspect} on #{context.class}")
      return false
    end

    !!context.public_send(callback)
  end
end
