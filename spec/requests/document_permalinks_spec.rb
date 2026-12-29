# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Document permalinks', type: :request do
  include Devise::Test::IntegrationHelpers
  include ActiveSupport::Testing::TimeHelpers

  let(:category) { DocumentCategory.create!(name: 'Directories') }
  let(:document) { category.documents.create!(name: 'Student directory', available_to_public: true) }
  let(:path) { document_path(document) }

  def attach_directory(contents)
    document.file.attach(io: StringIO.new(contents), filename: 'directory.txt', content_type: 'text/plain')
    (@uploads ||= []) << document.file.blob
  end

  after { @uploads&.each(&:purge) }

  def expect_unavailable(url)
    get url
    expect(response).to have_http_status(:not_found)
    expect(response.headers['Location']).to be_nil
    expect(response.headers['Cache-Control']).to include('no-store')
  end

  def expect_download(url, contents)
    get url
    expect(response).to have_http_status(:found)
    expect(response.headers['Cache-Control']).to include('no-store')
    location = response.location
    expect(URI(location).path).to start_with('/rails/active_storage/disk/')
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to eq(contents)
    location
  end

  it 'resolves the same public path after replacement and expiration' do
    attach_directory('1949')
    permalink = path
    expect(permalink).to eq("/documents/#{document.id}")
    issued = expect_download(permalink, '1949')
    travel ActiveStorage.service_urls_expire_in + 1.second do
      get issued
      expect(response).to have_http_status(:not_found)
      expect_download(permalink, '1949')
      attach_directory('1950')
      expect_download(permalink, '1950')
    end
  end

  it 'signs a new disk URL after rotating the storage signing key' do
    attach_directory('1949')
    issued = expect_download(path, '1949')
    verifier = ActiveSupport::MessageVerifier.new(SecureRandom.hex(64))
    allow(ActiveStorage).to receive(:verifier).and_return(verifier)
    get issued
    expect(response).to have_http_status(:not_found)
    expect_download(path, '1949')
  end

  it 'rechecks visibility while an issued service URL remains usable until expiry' do
    attach_directory('1949')
    issued = expect_download(path, '1949')
    document.update!(available_to_public: false)
    expect_unavailable(path)
    get issued
    expect(response.body).to eq('1949')
    sign_in create(:active_user)
    expect_download(path, '1949')
  end

  it 'honors category membership and the selected locality even for a member' do
    attach_directory('1949')
    here = create(:locality)
    elsewhere = create(:locality)
    sign_in create(:active_user)
    expect_download(document_path(document, locality_slug: elsewhere.slug), '1949')
    document.localities << here
    expect_unavailable(path)
    expect_download(document_category_document_path(category, document, locality_slug: here.slug), '1949')
    expect_unavailable(document_category_document_path(DocumentCategory.create!(name: 'Maps'), document))
    expect_unavailable(document_category_document_path(-1, document))
  end

  it 'counts only visible documents on the category page' do
    allow(AppConfig).to receive(:[]).and_call_original
    allow(AppConfig).to receive(:[]).with(:document_category_page).and_return(true)
    category.documents.create!(name: 'Visible directory', available_to_public: true)
    category.documents.create!(name: 'Private')
    category.documents.create!(name: 'Elsewhere', available_to_public: true, localities: [create(:locality)])
    get documents_path(locality_slug: create(:locality).slug)
    expect(response.parsed_body.at_css('#documents').text).to include('1 document')
  end

  it 'reports a missing record or attachment without a redirect' do
    expect_unavailable(document_path(-1))
    expect_unavailable(path)
    expect(response.body).to include('Missing file')
  end

  it 'returns a storage 404 when the backing file is gone' do
    attach_directory('1949')
    document.file.blob.delete
    get path
    expect(response).to have_http_status(:found)
    follow_redirect!
    expect(response).to have_http_status(:not_found)
  end

  it 'keeps external links direct and never redirects to stored or supplied URLs' do
    document.update!(url: 'https://example.org/directory')
    get documents_path
    expect(response.parsed_body.at_css('#documents h3 a')['href']).to eq(document.url)
    expect_unavailable(document_path(document, url: 'https://other.example.org'))
    document.update!(url: 'javascript:alert(1)')
    get documents_path
    expect(response.parsed_body.at_css('#documents h3 a')).to be_nil
    expect(response.body).to include('INVALID URL')
    expect_unavailable(path)
  end
end
