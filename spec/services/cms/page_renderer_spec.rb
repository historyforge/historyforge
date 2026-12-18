# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Cms::PageRenderer do
  it 'escapes plain text while rendering the 404 page template and its captured view' do
    page = Cms::Page.new(
      url_path: '/404_error',
      template: '<article>{{ missing_path }}{{ content }}</article>'
    )
    view = ActionController::Base.new.view_context
    view.extend(CmsHelper)
    content = view.content_tag(:p, 'Page not found')
    described_class.expire(page)

    result = described_class.run(page, view, missing_path: '/<missing>', content:)

    expect(result).to include('<article>/&lt;missing&gt;<p>Page not found</p></article>')
    expect(result).to be_html_safe
  ensure
    described_class.expire(page)
  end

  it 'compiles updated content even when another process cached the previous template' do
    page = Cms::Page.new(url_path: '/edited_page', template: '<article>Before</article>')
    view = ActionController::Base.new.view_context
    view.extend(CmsHelper)
    expect(described_class.run(page, view)).to include('<article>Before</article>')

    fresh_page = Cms::Page.new(url_path: page.url_path, template: '<article>After</article>')

    expect(described_class.run(fresh_page, view)).to include('<article>After</article>')
  ensure
    described_class.expire(page)
  end
end
