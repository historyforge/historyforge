# frozen_string_literal: true

class Cms::PagesController < ApplicationController
  include MultipartUploads

  layout 'application', except: [:show]
  before_action :load_page, only: %i[show edit update destroy]
  before_action :check_page_access, only: [:show]

  def index
    authorize! :manage, Cms::Page
    @search = Cms::Page.ransack(params[:q])
    @pages = @search.result.page(params[:page] || 1)
  end

  def show
    render_html_template layout: 'cms'
  end

  def new
    @page = Cms::Page.generate
    authorize! :create, @page
    return unless params[:page]

    page_params = params[:page]
    @page.url_path   = page_params[:url_path].sub(/\A\//, '')
    @page.controller = page_params[:controller].to_s
    @page.action     = page_params[:action].to_s
  end

  def edit
    authorize! :update, @page
  end

  def create
    @page = Cms::Page.new
    authorize! :create, @page
    if @page.update(resource_params)
      flash[:notice] = "Successfully created page \"#{@page.title}\"!"
      redirect_to params[:next] == 'edit' ? edit_cms_page_path(@page) : @page
    else
      render_form_with_errors(:new)
    end
  end

  def update
    authorize! :update, @page
    if @page.update resource_params
      flash[:notice] = "Successfully updated page \"#{@page.title}\"!"
      redirect_to params[:next] == 'edit' ? edit_cms_page_path(@page) : @page
    else
      render_page_errors
    end
  end

  def destroy
    authorize! :destroy, @page
    if @page.destroy
      flash[:notice] = "Successfully deleted page \"#{@page.title}\"!"
      redirect_to action: :index
    else
      flash[:error] = 'Sorry we could not delete the page.'
      redirect_to @page
    end
  end

  private

  # Keep the live form on validation failure. A full HTML response necessarily
  # clears the browser's selection, so warn when the request included new files.
  def render_page_errors
    respond_to do |format|
      format.turbo_stream { render_upload_alert(helpers.error_messages_for(@page)) }
      format.html do
        if @page.widgets.grep(Cms::MediaWidget).any? { |widget| widget.file.attached? && widget.file.blob.new_record? }
          flash.now[:error] = 'The page was not saved. Select your files again before saving.'
        end
        render_form_with_errors(:edit)
      end
    end
  end

  def resource_params
    attributes = params.require(:cms_page).permit(
      :title, :show_title, :automatic_url_alias, :url_path, :published,
      :controller, :action, :browser_title, :keywords, :description, :template, :notes,
      widgets_attributes: %i[
        id type human_name name css_clear css_class css_id access_callback _destroy
        html file bootstrap_class alignment style width height alt_text caption
        outlink new_tab nofollow title description embed_url embed_code
      ]
    )
    Cms::WidgetUploads.validate!(@page, attributes[:widgets_attributes]) if attributes.key?(:widgets_attributes)
    attributes
  end

  def load_page
    if params[:id]
      @page = Cms::Page.find params[:id]
    elsif params[:path]
      url_path = "/#{params[:path]}"
      @page = Cms::Page.where(url_path: url_path).includes(:widgets).first
    end
    page_not_found if @page.blank?
  end

  def check_page_access
    check_access_via_callback

    if @page.controller.present? && @page.action.present?
      page_not_found unless can?(:update, @page)
    elsif !@page.published?
      if can?(:update, @page)
        flash[:notice] = 'This page is not published. You can see it only because you can edit pages.'
      else
        page_not_found
      end
    end
  end

  def check_access_via_callback
    access_callback = @page.access_callback
    return unless access_callback
    return unless respond_to?(access_callback)

    raise CanCan::AccessDenied unless public_send(access_callback)
  end
end
