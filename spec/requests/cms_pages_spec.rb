# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'CMS pages', type: :request do
  include Devise::Test::IntegrationHelpers

  it 'offers administrators an edit link on a standalone page before and after unpublishing' do
    sign_in create(:administrator)
    page = Cms::Page.create!(title: 'Transcriber notes', url_path: '/transcriber-notes', published: true)
    edit_link = "a[href='#{edit_cms_page_path(page)}']"

    get page.url_path
    expect(response).to have_http_status(:ok)
    html = Nokogiri::HTML(response.body)
    expect(html.at_css(edit_link)&.text).to eq('Edit this Page')
    expect(html.css('#main-header a').map(&:text)).not_to include('CMS this Page')

    patch cms_page_path(page), params: { cms_page: { published: '0' } }
    expect(response).to redirect_to(cms_page_path(page))
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(page.reload.published?).to be(false)
    expect(Nokogiri::HTML(response.body).at_css(edit_link)&.text).to eq('Edit this Page')
  end

  it 'offers CMS this Page only on controllers that support CMS application pages' do
    sign_in create(:administrator)

    get new_contact_path
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).css('#main-header a').map(&:text)).to include('CMS this Page')

    get person_path(create(:person))
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).css('#main-header a').map(&:text)).not_to include('CMS this Page')
  end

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
