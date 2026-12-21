# frozen_string_literal: true

module ItemNavigationHelper
  def previous_nav_link(path, text: 'Prev')
    content_for(:pills) { previous_nav_button(path, text:) }
  end

  def next_nav_link(path, text: 'Next')
    content_for(:pills) { next_nav_button(path, text:) }
  end

  # @return [ActiveSupport::SafeBuffer] A previous-record link for a page or frame.
  def previous_nav_button(path, text: 'Prev')
    link_to path, class: 'btn btn-light', rel: 'prev nofollow', data: { turbo_prefetch: false }, aria: { label: text } do
      content_tag(:i, '', class: 'fa fa-chevron-left') +
        content_tag(:span, " #{text}", class: 'd-none d-lg-inline')
    end
  end

  # @return [ActiveSupport::SafeBuffer] A next-record link for a page or frame.
  def next_nav_button(path, text: 'Next')
    link_to path, class: 'btn btn-light', rel: 'next nofollow', data: { turbo_prefetch: false }, aria: { label: text } do
      content_tag(:span, "#{text} ", class: 'd-none d-lg-inline') +
        content_tag(:i, '', class: 'fa fa-chevron-right')
    end
  end
end
