# frozen_string_literal: true

module CmsHandling
  extend ActiveSupport::Concern

  included do
    self.cms_application_pages = true
    before_action :check_cms_for_page
    layout :cms_choose_layout
  end

  private

  def check_cms_for_page
    a = params[:action]
    a = 'new' if a == 'create'
    a = 'edit' if a == 'update'
    @page = Cms::ApplicationPageLookup.find(self.class.name, a)
  end

  def cms_choose_layout
    @page.present? ? 'cms' : 'application'
  end
end
