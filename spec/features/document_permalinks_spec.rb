# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe 'Sharing a library document', type: :feature, js: true do
  let(:browser) { page.driver.browser }
  let(:category) { DocumentCategory.create!(name: 'Directories') }
  let(:document) { category.documents.create!(name: 'Student directory', available_to_public: true) }

  before do
    document.file.attach(io: StringIO.new('Baker Dormitories'), filename: 'directory.txt', content_type: 'text/plain')
    visit documents_path
    click_link category.name
  end

  after { document.file.purge }

  it 'copies the absolute permalink and opens the current file from the title' do
    origin = page.evaluate_script('window.location.origin')
    permalink = "#{origin}/documents/#{document.id}"
    expect(page).to have_link(document.name, href: document_path(document))
    expect(page).to have_link('Copy permanent link', href: document_path(document))
    browser.execute_cdp('Browser.grantPermissions', origin: origin,
                                                    permissions: %w[clipboardReadWrite clipboardSanitizedWrite])
    click_link 'Copy permanent link'
    expect(page).to have_css('[role="status"]', text: 'Link copied.')
    expect(page.evaluate_async_script('navigator.clipboard.readText().then(arguments[0])')).to eq(permalink)

    Dir.mktmpdir do |directory|
      browser.execute_cdp('Browser.setDownloadBehavior', behavior: 'allow', downloadPath: directory)
      click_link document.name
      contents = page.document.synchronize(errors: [Errno::ENOENT]) do
        File.binread(File.join(directory, 'directory.txt'))
      end
      expect(contents).to eq('Baker Dormitories')
    ensure
      browser.execute_cdp('Browser.setDownloadBehavior', behavior: 'default')
    end
  ensure
    browser.execute_cdp('Browser.resetPermissions')
  end
end
