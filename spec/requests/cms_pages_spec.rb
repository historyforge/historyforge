# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'CMS pages', type: :request do
  include Devise::Test::IntegrationHelpers

  it 'saves an existing document widget with custom CSS classes' do
    sign_in create(:administrator)
    page = Cms::Page.create!(title: 'Archives', url_path: '/archives', template: '{{document}}')
    document = page.widgets.create!(type: 'Cms::Document', name: 'document', human_name: 'Document',
                                    title: 'Archive guide')

    patch cms_page_path(page), params: {
      cms_page: { widgets_attributes: { '0' => { id: document.id, css_class: 'featured archive' } } }
    }

    expect(response).to redirect_to(cms_page_path(page))
    follow_redirect!
    expect(response).to have_http_status(:ok)
    html = Nokogiri::HTML(response.body)
    expect(html.at_css('div.cms-slide.cms-document.featured.archive a')&.text).to eq('Archive guide')
  end
end
