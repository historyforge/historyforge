# == Schema Information
#
# Table name: cms_page_widgets
#
#  id          :integer          not null, primary key
#  cms_page_id :integer
#  type        :string
#  data        :jsonb
#  created_at  :datetime         not null
#  updated_at  :datetime         not null
#
# Indexes
#
#  index_cms_page_widgets_on_cms_page_id  (cms_page_id)
#

# frozen_string_literal: true

class Cms::Document < Cms::PageWidget

  has_one_attached :file

  json_attribute :title, as: :string
  json_attribute :description, as: :string

  before_save :cache_html

  # @return [String, false] A relative download path, or false when no file is attached.
  def url
    file.attached? && Rails.application.routes.url_helpers.rails_blob_path(file, only_path: true)
  end

  # @return [ActiveSupport::SafeBuffer] The document link and optional caption for the widget cache.
  def render
    DocumentRenderer.new(self).render
  end

  class DocumentRenderer
    include ActionView::Helpers::TagHelper
    attr_reader :document
    def initialize(document)
      @document = document
    end
    def render
      # link with title
      html = content_tag :a, document.title, {
        href: document.url,
        target: '_blank'
      }
      # description
      html << content_tag(:p, document.description, class: 'caption') if document.description?

      # put them together
      html_options = { class: ['cms-slide', 'cms-document', document.css_class.presence] }
      html_options[:id] = document.css_id if document.css_id?
      if document.css_clear.present? && document.css_clear != 'none'
        html_options[:style] = "clear: #{document.css_clear};"
      end

      content_tag :div, html, html_options
    end
  end
end
