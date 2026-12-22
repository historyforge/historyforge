# frozen_string_literal: true

module ItemNavigationHelper
  # @return [ActiveSupport::SafeBuffer] A link to the previous result.
  def previous_nav_button(path, text: 'Previous')
    link_to path, class: 'btn btn-light', rel: 'prev nofollow', data: { turbo_prefetch: false }, aria: { label: text } do
      content_tag(:i, '', class: 'fa fa-chevron-left') +
        content_tag(:span, " #{text}", class: 'd-none d-lg-inline')
    end
  end

  # @return [ActiveSupport::SafeBuffer] A link to the next result.
  def next_nav_button(path, text: 'Next')
    link_to path, class: 'btn btn-light', rel: 'next nofollow', data: { turbo_prefetch: false }, aria: { label: text } do
      content_tag(:span, "#{text} ", class: 'd-none d-lg-inline') +
        content_tag(:i, '', class: 'fa fa-chevron-right')
    end
  end
end
