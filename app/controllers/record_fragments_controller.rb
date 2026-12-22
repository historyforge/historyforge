# frozen_string_literal: true

# Serves session-specific navigation and locality controls separately from
# the cached record document at the same record URL.
class RecordFragmentsController < ApplicationController
  include RecordNavigationContext

  FRAGMENTS = %w[navigation localities].freeze

  # @param request [ActionDispatch::Request] The candidate record request.
  # @param formats [Array<Mime::Type>] Formats the record URL offers.
  # @return [Boolean] Whether this is an HTML request for a live fragment.
  def self.matches_request?(request, formats:)
    FRAGMENTS.include?(request.query_parameters['record_fragment']) && request.negotiate_mime(formats) == Mime[:html]
  end

  before_action :no_store, :report_fragment_bypass

  # Loads the same readable record as the full page before returning its fragment.
  def show
    @record = resource_class.find(params[:id])
    authorize! :read, @record

    respond_to do |format|
      format.html do
        case request.query_parameters['record_fragment']
        when 'localities' then render_locality_fragment
        when 'navigation' then render_navigation_fragment
        else head :not_found
        end
      end
      format.any { head :not_acceptable }
    end
  end

  private

  def report_fragment_bypass
    return unless DetailPages::Cache.enabled?

    response.set_header(self.class::CACHE_HEADER, 'BYPASS')
    Rails.logger.info([self.class::CACHE_LOG_LABEL, 'status=BYPASS', fragment_log_context].compact.join(' '))
  end

  # @return [String, nil] Extra context for the document cache log, such as a census year.
  def fragment_log_context = nil
end
