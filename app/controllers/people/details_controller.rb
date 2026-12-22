# frozen_string_literal: true

module People
  class DetailsController < ApplicationController
    include CachesDetailPage
    include RecordNavigationContext

    NAVIGATION_FILTERS = MainController::NAVIGATION_FILTERS

    # Renders the detail document or a live fragment after checking read access.
    # Only ordinary anonymous HTML requests may use the shared document cache.
    def show
      fragment = detail_record_fragment
      no_store if fragment || user_signed_in?
      prepare_detail_cache(full_document: standard_detail_document?(fragment))
      return if render_cached_detail

      # The Forge layout uses the model to offer an editor a link out of the frame.
      @person = Person.find params[:id]
      authorize! :read, @person
      respond_to do |format|
        format.html { render_html_detail(fragment) }
        format.any { head :not_acceptable }
      end
    end

    private

    def render_html_detail(fragment)
      case fragment
      when 'localities' then render_locality_fragment
      when 'navigation' then render_navigation_fragment
      else
        render_detail_page do |public_document|
          navigation = search_navigation_context unless public_document || params[:forge_view] == '1'
          BuildDetailPage.call(
            person: @person,
            census_readable: method(:census_record_readable?),
            ability: current_ability,
            url_options: url_options.except(:_recall),
            navigation:
          )
        end
      end
    end

    # @return [String] The grid's persisted search key for navigation on detail pages.
    def search_key
      MainController.name
    end

    # @return [Boolean] Whether the cache may satisfy this request's negotiated format.
    def cacheable_detail_request?
      cacheable_html_detail_request?(:html)
    end

    def capture_detail_cache(read_only:)
      DetailPageCache.capture(id: request.path_parameters[:id], context: detail_cache_context, read_only:)
    end

    def detail_cache_suspended? = DetailPageCache.suspended?

    # Apply the same record authorization as an uncached HTML request.
    def authorize_cached_detail!
      authorize! :read, Person.uncached { Person.find(params[:id]) }
    end

    def report_detail_cache(status)
      response.set_header('X-HistoryForge-People-Cache', status)
      Rails.logger.info("People detail cache status=#{status}")
    end

    def render_locality_fragment
      navigation = explicit_grid_navigation(*NAVIGATION_FILTERS)
      render partial: 'layouts/person_locality_menu',
             locals: { localities: LocalityPicker.entries, active_locality: Current.locality_id,
                       return_path: person_path(@person, navigation:) }
    end

    def render_navigation_fragment
      navigation = search_navigation_context
      render partial: 'layouts/detail_navigation_frame',
             locals: { frame_id: 'person-record-navigation',
                       previous_path: previous_person_path(@person, navigation:),
                       next_path: next_person_path(@person, navigation:) }
    end
  end
end
