# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'CMS pages', type: :request do
  include Devise::Test::IntegrationHelpers

  include CensusPublicationSettings

  it 'renders schedule choices for each visitor without saving them in the CMS preview' do
    set_census_publication(1920, public: false, private: true)
    home = Cms::Page.create!(title: 'Home', controller: 'HomeController', action: 'index',
                             template: '{{global_search}}')
    user = create(:active_user)
    sign_in user
    get root_path
    expect(response.parsed_body.at_css('#public-filter option[value="us_federal_1920"]')).to be_present
    expect(home.reload.dummy_vars.map(&:name)).not_to include('global_search')
    sign_out user
    get root_path
    expect(response.parsed_body.at_css('#public-filter')).to be_present
    expect(response.parsed_body.at_css('#public-filter option[value="us_federal_1920"]')).to be_nil
  end

  it 'lists the homepage components before the first render and alongside saved widgets' do
    sign_in create(:administrator)
    home = Cms::Page.create!(title: 'Home', controller: 'HomeController', action: 'index')
    home.widgets.create!(type: 'Cms::Document', name: 'guide', human_name: 'Guide', title: 'Visitor guide')
    tags = %w[{{content}} {{global_search}} {{person_finder}} {{home_finder}} {{sponsors}} {{guide}}]

    get edit_cms_page_path(home)
    expect(response.parsed_body.css('#template .alert p code').map(&:text)).to match_array(tags)

    patch cms_page_path(home), params: { cms_page: { template: tags.join } }
    get root_path
    html = response.parsed_body
    expect(html.css('form.public-search').sole['action']).to eq(global_search_path)
    expect(html.at_css('#search-people-input')).to be_present
    expect(html.at_css('#search-buildings-input')).to be_present
    expect(html.text).to include('National Endowment for the Humanities', 'Visitor guide')

    get edit_cms_page_path(home)
    expect(response.parsed_body.css('#template .alert p code').map(&:text)).to match_array(tags)
  end

  it 'keeps homepage components out of standalone page templates' do
    sign_in create(:administrator)
    page = Cms::Page.create!(title: 'Tour', url_path: '/tour')
    get edit_cms_page_path(page)
    expect(response.parsed_body.css('#template .alert p code').map(&:text)).to eq(['{{content}}'])
  end

  it 'uses the highest-ID visible widget when multiple widgets share a template name' do
    page = Cms::Page.create!(title: 'Guides', url_path: '/guides', template: '{{guide}}', published: true)
    attrs = { type: 'Cms::Document', name: 'guide', human_name: 'Guide' }
    original = page.widgets.create!(**attrs, title: 'First guide')
    page.widgets.create!(**attrs, title: 'Public guide')
    page.widgets.create!(**attrs, title: 'Member guide', access_callback: 'user_signed_in?')
    original.update!(title: 'Revised first guide')

    get page.url_path
    expect(response.parsed_body.css('.cms-document a').map(&:text)).to eq(['Public guide'])

    sign_in create(:active_user)
    get page.url_path
    expect(response.parsed_body.css('.cms-document a').map(&:text)).to eq(['Member guide'])
  end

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
