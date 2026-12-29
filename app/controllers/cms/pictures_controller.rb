# frozen_string_literal: true

class Cms::PicturesController < ApplicationController
  # Issue a signed variant URL only to readers of both the page and its picture.
  # A denial is indistinguishable from an absent or empty picture section.
  def show
    no_store
    picture = Cms::Picture.find_by(id: params[:id])
    return head :not_found unless picture && readable?(picture) && picture.file.attached?

    size = ResizeToFit.call(style: params[:style], device: params[:device])
    redirect_to picture.file.variant(resize_to_fit: size)
  end

  private

  def readable?(picture)
    page = picture.page
    (Cms::Visibility.public_page?(page) || can?(:update, page)) &&
      Cms::Visibility.allowed?(self, page.access_callback) &&
      Cms::Visibility.allowed?(view_context, picture.access_callback)
  end
end
