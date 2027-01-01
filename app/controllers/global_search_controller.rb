# frozen_string_literal: true

# Public discovery within the visitor's selected locality. Query URLs carry no session search state.
class GlobalSearchController < ApplicationController
  include BotDetection
  include HumanCheck

  prepend_before_action :protect_search

  # GET /search accepts plain text, an available filter and a one-based page.
  # Invalid input, unavailable evidence and timeouts must never look like zero hits.
  def index
    return reject_unsupported_format unless accepts_html?
    return unless require_human_check

    inputs = params.slice(:q, :filter, :page, :partial, :interpret)
    return if inputs.empty?
    return head :bad_request unless valid_inputs?(inputs)

    search
  end

  private

  # Keep search responses out of shared caches and reject recognized
  # crawlers before starting the verification flow.
  def protect_search
    protect_human_check_response
    head :not_found if bot?
  end

  def valid_inputs?(inputs)
    inputs.values.all?(String) && (!inputs.key?(:partial) || inputs[:partial] == 'names')
  end

  def search
    @query = params[:q]
    @filter = params[:filter] unless params[:filter] == ''
    @results = GlobalSearch::Search.call(@query, user: current_user, **search_options)
    @passages = GlobalSearch::Passages.call(@results.hits, @query)
  rescue GlobalSearch::Terms::Invalid => e
    search_error(e.message, :bad_request)
  rescue GlobalSearch::Search::TimedOut => e
    service_error(e, 'The search took too long. Try adding a name or choosing a record type.')
  rescue GlobalSearch::Search::UnavailableEvidence => e
    service_error(e, 'A matching record is no longer available. Please search again.')
  end

  def search_options
    { page: page_number, filter: @filter, partial_names: params[:partial] == 'names', interpret: params[:interpret] }
  end

  # Bound decimal input before conversion. With 20 hits per page the largest
  # page addressable by a PostgreSQL offset has 18 digits. Search checks the offset.
  def page_number
    page = params.fetch(:page, '1')
    raise GlobalSearch::Terms::Invalid, 'Choose a valid page.' unless page.match?(/\A[1-9]\d{0,17}\z/)

    page.to_i
  end

  def service_error(error, message)
    Rails.error.report(error)
    search_error(message, :service_unavailable)
  end

  def search_error(message, status)
    @error = message
    render :index, status:
  end
end
