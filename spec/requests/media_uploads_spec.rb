# frozen_string_literal: true

require 'rails_helper'
require 'vips'

RSpec.describe 'Media upload boundaries', type: :request do
  include Devise::Test::IntegrationHelpers

  def expect_denied_upload(path)
    blob = { filename: 'picture.png', content_type: 'image/png', byte_size: 3,
             checksum: Digest::MD5.base64digest('abc') }
    expect { post path, params: { blob: }, as: :json }.not_to change(ActiveStorage::Blob, :count)
    expect(response).to have_http_status(:not_found)
    expect(response.body).to be_empty
    expect(response.headers['Location']).to be_nil
  end

  it 'refuses anonymous uploads at the original Rails endpoint' do
    expect_denied_upload('/rails/active_storage/direct_uploads')
  end

  it 'refuses signed-in contributors at the formatted endpoint' do
    sign_in create(:active_user)
    expect_denied_upload(rails_direct_uploads_path(format: :json))
  end

  it 'requires even administrators to upload through a record' do
    sign_in create(:administrator)
    expect_denied_upload(rails_direct_uploads_path)
  end

  let(:cms_page) { Cms::Page.create!(title: 'Gallery', url_path: '/gallery', template: '{{picture}}', published: true) }
  let(:picture) { cms_page.widgets.create!(type: 'Cms::Picture', name: 'picture', human_name: 'Picture') }
  let(:bytes) { Vips::Image.black(20, 10).pngsave_buffer }
  let(:admin) { create(:administrator) }

  def upload(data = bytes, name: 'picture.png', mime: 'image/png')
    Rack::Test::UploadedFile.new(StringIO.new(data), mime, true, original_filename: name)
  end

  def submit_picture(file, type: 'Cms::Picture')
    patch cms_page_path(cms_page), params: {
      cms_page: { widgets_attributes: { '0' => { id: picture.id, type:, file: } } }
    }
  end

  it 'blocks even a previously issued disk upload URL' do
    blob = ActiveStorage::Blob.create_before_direct_upload!(
      filename: 'picture.png', content_type: 'image/png', byte_size: bytes.bytesize,
      checksum: Digest::MD5.base64digest(bytes)
    )
    url = ActiveStorage::Current.set(url_options: { host: 'www.example.com' }) { blob.service_url_for_direct_upload }
    put url, params: bytes, headers: { 'CONTENT_TYPE' => 'image/png' }
    expect(response).to have_http_status(:not_found)
    expect(blob.service.exist?(blob.key)).to be(false)
  end

  it 'requires permission on the page for a multipart upload' do
    sign_in create(:active_user)
    expect { submit_picture(upload) }.not_to change(ActiveStorage::Blob, :count)
    expect(response).to redirect_to(root_path)
    expect(picture.reload.file).not_to be_attached
  end

  it 'checks page creation permission before assigning nested uploads' do
    attrs = { title: 'New page', url_path: '/another', widgets_attributes: [
      { type: 'Cms::Picture', name: 'photo', human_name: 'Photo', file: upload }
    ] }
    expect { post cms_pages_path, params: { cms_page: attrs } }.not_to change(ActiveStorage::Blob, :count)
    expect(response).to redirect_to(root_path)
    expect(Cms::Page.exists?(url_path: '/another')).to be(false)
  end

  it 'requires a CSRF token even for an administrator' do
    sign_in admin
    original = Cms::PagesController.allow_forgery_protection
    Cms::PagesController.allow_forgery_protection = true
    expect { submit_picture(upload) }.to raise_error(ActionController::InvalidAuthenticityToken)
    expect(picture.reload.file).not_to be_attached
  ensure
    Cms::PagesController.allow_forgery_protection = original
  end

  it 'serves the saved picture through the published page to a signed-out visitor' do
    sign_in admin
    expect { submit_picture(upload) }.to change(ActiveStorage::Blob, :count).by(1)
    expect(response).to redirect_to(cms_page_path(cms_page))
    sign_out admin
    get cms_page.url_path
    src = response.parsed_body.at_css('.cms-image img')['src']
    get src
    expect(response).to have_http_status(:found)
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body.b).to eq(bytes)
  ensure
    picture.reload.file.purge
  end

  it 'rejects forged image metadata, mismatched extensions and oversized images before persistence' do
    sign_in admin
    [upload('not an image'), upload(bytes, name: 'image.jpg'), upload(bytes.ljust(10.megabytes + 1, 'x'))].each do |file|
      expect { submit_picture(file) }.not_to change(ActiveStorage::Blob, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(picture.reload.file).not_to be_attached
    end
  end

  it 'uses the persisted widget type despite a changed hidden field' do
    sign_in admin
    file = upload("%PDF-1.4\n%%EOF", name: 'guide.pdf', mime: 'application/pdf')
    expect { submit_picture(file, type: 'Cms::Document') }.not_to change(ActiveStorage::Blob, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(picture.reload.file).not_to be_attached
  end

  it 'rejects a signed download ID on all attachment forms, even with write permission' do
    source = Photograph.create!(file: { io: StringIO.new(bytes), filename: 'private.png' }, created_by: create(:active_user))
    signed_id = source.file.blob.signed_id
    sign_in create(:active_user)
    expect { post photographs_path, params: { photograph: { file: signed_id } } }.not_to change(Photograph, :count)
    expect(response).to have_http_status(:unprocessable_content)
    sign_in admin
    submit_picture(signed_id)
    expect(response).to have_http_status(:unprocessable_content)
    expect(picture.reload.file).not_to be_attached
    category = DocumentCategory.create!(name: 'Guides')
    expect do
      post documents_path, params: { document: { document_category_id: category.id, file: signed_id } }
    end.not_to change(Document, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(source.file.blob.attachments.count).to eq(1)
  ensure
    source.file.purge
  end

  it 'does not accept a widget belonging to another page' do
    sign_in admin
    other = Cms::Page.create!(title: 'Other', url_path: '/other')
    attrs = { id: picture.id, file: upload }
    expect do
      patch cms_page_path(other), params: { cms_page: { widgets_attributes: [attrs] } }
    end.to raise_error(ActiveRecord::RecordNotFound)
    expect(picture.reload.file).not_to be_attached
  end

  it 'allows contributors to upload photographs and administrators to upload ordinary documents' do
    sign_in create(:active_user)
    expect do
      post photographs_path, params: { photograph: { file: upload, caption: 'Bridge' } }
    end.to change(Photograph, :count).by(1)
    photo = Photograph.find_by!(caption: 'Bridge')
    expect(photo.file.download).to eq(bytes)

    sign_in admin
    category = DocumentCategory.create!(name: 'Maps')
    pdf = Rails.root.join('spec/fixtures/files/blank.pdf').binread
    post documents_path, params: {
      document: { document_category_id: category.id, file: upload(pdf, name: 'map.pdf', mime: 'application/pdf') }
    }
    document = category.documents.sole
    expect(document.file.download).to eq(pdf)
  ensure
    photo&.file&.purge
    document&.file&.purge
  end

  it 'publishes playable audio and a downloadable document from a new page' do
    sign_in admin
    pdf = Rails.root.join('spec/fixtures/files/blank.pdf').binread
    wave = ['RIFF', 836, 'WAVEfmt ', 16, 1, 1, 8000, 8000, 1, 8, 'data', 800].pack('a4Va8VvvVVvva4V') + "\x80".b * 800
    attrs = [
      { type: 'Cms::Document', name: 'guide', human_name: 'Guide', title: 'Guide',
        file: upload(pdf, name: 'guide.pdf', mime: 'application/pdf') },
      { type: 'Cms::Audio', name: 'clip', human_name: 'Clip', css_clear: 'both',
        file: upload(wave, name: 'clip.wav', mime: 'audio/wav') }
    ]
    post cms_pages_path, params: {
      cms_page: { title: 'Tour', url_path: '/tour', published: true, template: '{{guide}}{{clip}}', widgets_attributes: attrs }
    }
    page = Cms::Page.find_by!(url_path: '/tour')
    expect(response).to redirect_to(cms_page_path(page))
    sign_out admin
    get page.url_path
    html = response.parsed_body
    expect(html.at_css('.cms-audio')['style']).to eq('clear: both;')
    { html.at_css('.cms-document a')['href'] => pdf, html.at_css('audio source')['src'] => wave }.each do |path, data|
      get path
      follow_redirect!
      expect(response).to have_http_status(:ok)
      expect(response.body.b).to eq(data)
    end
  ensure
    page&.widgets&.each { |widget| widget.file.purge }
  end

  it 'warns about cleared selections when an HTML page validation response replaces the form' do
    sign_in admin
    widgets = { '0' => { id: picture.id, file: upload } }
    expect do
      patch cms_page_path(cms_page), params: { cms_page: { title: '', widgets_attributes: widgets } }
    end.not_to change(ActiveStorage::Blob, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.at_css('#alerts').text).to include('Select your files again')
    expect(picture.reload.file).not_to be_attached
  end
end
