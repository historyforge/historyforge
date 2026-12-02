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
end
