# frozen_string_literal: true

# Serves the visitor's locality menu at the same record URL as the cached document.
class RecordFragmentsController < ApplicationController
  include RecordNavigationContext

  # @param request [ActionDispatch::Request] The candidate record request.
  # @param formats [Array<Mime::Type>] Formats the record URL offers.
  # @return [Boolean] Whether this is an HTML request for the locality menu.
  def self.matches_request?(request, formats:)
    request.query_parameters['record_fragment'] == 'localities' && request.negotiate_mime(formats) == Mime[:html]
  end

  before_action :no_store, :report_fragment_bypass

  # Loads the same readable record as the full page before returning its fragment.
  def show
    @record = resource_class.find(params[:id])
    authorize! :read, @record

    respond_to do |format|
      format.html { render_locality_fragment }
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
