# frozen_string_literal: true

# Public, installation-wide discovery. Query URLs carry no session search state.
class GlobalSearchController < ApplicationController
  # GET /search accepts plain text, a public filter and a one-based page.
  # Invalid input, unavailable evidence and timeouts must never look like zero hits.
  def index
    return reject_unsupported_format unless accepts_html?

    response.set_header('X-Robots-Tag', 'noindex')
    inputs = params.slice(:q, :filter, :page, :partial)
    return if inputs.empty?
    return head :bad_request unless valid_inputs?(inputs)

    search
  end

  private

  def valid_inputs?(inputs)
    inputs.values.all?(String) && (!inputs.key?(:partial) || inputs[:partial] == 'names')
  end

  def search
    @query = params[:q]
    @filter = params[:filter] unless params[:filter] == ''
    partial = params[:partial] == 'names'
    @results = GlobalSearch::Search.call(@query, page: page_number, filter: @filter, partial_names: partial)
  rescue GlobalSearch::Terms::Invalid => e
    search_error(e.message, :bad_request)
  rescue GlobalSearch::Search::TimedOut => e
    service_error(e, 'The search took too long. Try adding a name or choosing a record type.')
  rescue GlobalSearch::Search::UnavailableEvidence => e
    service_error(e, 'A matching record is no longer available. Please search again.')
  end

  def page_number
    page = params.fetch(:page, '1')
    raise GlobalSearch::Terms::Invalid, 'Choose a valid page.' unless page.match?(/\A[1-9]\d{0,2}\z/)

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
