# frozen_string_literal: true

class ApplicationController < ActionController::Base
  # Controllers with fixed layouts can opt out of CMS application pages.
  class_attribute :cms_application_pages, instance_accessor: false, default: false

  include FormErrors
  include CensusAccess
  include TravelingLink
  include LoadSettings

  impersonates :user
  protect_from_forgery with: :exception

  around_action :set_current_attributes
  before_action :configure_permitted_parameters, if: :devise_controller?
  before_action :set_paper_trail_whodunnit

  if Rails.env.production?
    rescue_from ActiveRecord::RecordNotFound,
                ActionController::RoutingError,
                ActionController::MethodNotAllowed, with: :page_not_found
  end

  rescue_from ActionController::UnknownFormat, with: :unsupported_format
  rescue_from CanCan::AccessDenied, with: :permission_denied
  rescue_from ActionDispatch::Http::Parameters::ParseError, SearchQueryBuilder::InvalidFilters, with: :invalid_request_parameters

  helper_method :can_census?, :creator_search_scope, :my_stuff_available?

  def check_administrator_role
    check_role('administrator')
  end

  def page_not_found
    @page = Cms::Page.find_or_initialize_by(controller: 'pages', action: '404')

    # Ensure that we have a custom 404 page
    if @page.new_record?
      @page.title = '404 Page Not Found'
      @page.url_path = '/404_error'
      @page.template = "The page was not found :(\r\n\r\n{{content}}"
      @page.save!
    end

    # This weirdness is needed so that it doesn't render the xml template for html
    respond_to do |format|
      format.html { render('cms/pages/page_404', status: :not_found, layout: 'cms') }
      format.json { render('cms/pages/page_404', status: :not_found, layout: 'cms') }
      format.xml { render('cms/pages/page_404', status: :not_found, layout: 'cms') }
    end

    true
  end

  protected

  def configure_permitted_parameters
    devise_parameter_sanitizer.permit :sign_up, keys: %i[login description email password password_confirmation]
    devise_parameter_sanitizer.permit :account_update, keys: %i[login description email password password_confirmation current_password]
    devise_parameter_sanitizer.permit(:accept_invitation, keys: %i[login password password_confirmation])
    devise_parameter_sanitizer.permit(:invite, keys: %i[login email])
  end

  def check_role(role)
    permission_denied unless user_signed_in? && current_user.has_role?(role)
  end

  def permission_denied
    signed_in = user_signed_in?
    flash[:error] = if signed_in
                      'Sorry you do not have permission to do that.'
                    else
                      'Your session may have expired. Please sign in again.'
                    end
    # Force a full page reload so the permanent header reflects logged-out state
    response.headers['Turbo-Visit-Control'] = 'reload' unless signed_in
    redirect_to root_path
  end

  private

  # @return [Boolean] Whether the client accepts HTML, including via a wildcard.
  def accepts_html?
    request.negotiate_mime([Mime[:html]]) == Mime[:html]
  end

  # Implicit rendering and respond_to raise UnknownFormat when no representation
  # matches. Preserve Rails' MissingExactTemplate error for a missing browser view.
  def unsupported_format(error)
    raise error unless error.instance_of?(ActionController::UnknownFormat)

    reject_unsupported_format
  end

  # Keep Rails from treating an empty 406 as executable JavaScript on a non-XHR GET.
  def reject_unsupported_format
    head :not_acceptable, content_type: 'text/plain'
  end

  # Check the request before Rails can fall back to HTML for JavaScript-only clients.
  def render_html_template(...)
    return reject_unsupported_format unless accepts_html?

    render(...)
  end

  def invalid_request_parameters
    head :bad_request
  end

  def my_stuff_available?
    user_signed_in? && [Building, Person, CensusRecord].any? { |resource| creator_search_scope(resource) }
  end

  def creator_search_scope(resource_class)
    return unless user_signed_in?

    return :all if current_ability.can?(:search_by_creator, resource_class)
    return current_user.id if current_ability.can?(:search_by_own_creator, resource_class)
  end

  def after_invite_path_for(_user)
    users_path
  end

  # @return [Boolean] Whether this request uses the visitor's locality selection.
  def use_locality_context?
    true
  end

  def set_current_attributes
    if use_locality_context?
      load_current_locality
    end
    yield
  ensure
    Current.reset
  end

  # A locality specified in the URL also becomes the visitor's selection.
  def load_current_locality
    if params[:locality_slug]
      Current.locality = Locality.find_by(slug: params[:locality_slug])
      Current.locality_id = Current.locality&.id
      session[:locality] = Current.locality_id
    elsif session[:locality]
      Current.locality = Locality.find_by(id: session[:locality])
      Current.locality_id = Current.locality&.id
      session.delete(:locality) unless Current.locality
    end
  end
end
