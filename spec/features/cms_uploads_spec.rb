# frozen_string_literal: true

require 'rails_helper'
require 'vips'

RSpec.describe 'CMS media uploads', type: :feature do
  # One tenth of a second of silent mono PCM at 8 kHz.
  def wave
    ['RIFF', 836, 'WAVEfmt ', 16, 1, 1, 8000, 8000, 1, 8, 'data', 800].pack('a4Va8VvvVVvva4V') + "\x80".b * 800
  end

  scenario 'adds all three sections with JavaScript and saves their files together' do
    sign_in create(:administrator)
    cms_page = Cms::Page.create!(title: 'Upload test', url_path: '/upload-test')
    visit edit_cms_page_path(cms_page)

    files = { 'picture.jpg' => Vips::Image.black(20, 10).jpegsave_buffer,
              'document.pdf' => Rails.root.join('spec/fixtures/files/blank.pdf').binread, 'audio.wav' => wave }
    Dir.mktmpdir do |dir|
      files.each do |filename, bytes|
        type = File.basename(filename, '.*')
        path = File.join(dir, filename)
        File.binwrite(path, bytes)
        find('#add-section .dropdown-toggle').click
        accept_prompt(with: type) { find("#add-#{type}-button").click }
        within('.page-section.active') do
          attach_file(type == 'document' ? 'Upload file' : 'File to upload', path)
        end
      end
      click_button 'Save & Edit'
      expect(page).to have_content('Successfully updated page')
      expect(page).to have_current_path(edit_cms_page_path(cms_page))
      widgets = cms_page.widgets.reload.index_by(&:name)
      expect(widgets.keys).to match_array(%w[picture document audio])
      files.each do |filename, bytes|
        widget = widgets.fetch(File.basename(filename, '.*'))
        expect(widget.file.filename.to_s).to eq(filename)
        expect(widget.file.download).to eq(bytes)
      end
    ensure
      cms_page.widgets.reload.each { |widget| widget.file.purge }
    end
  end

  scenario 'corrects a rejected picture in an existing section without losing the form' do
    sign_in create(:administrator)
    cms_page = Cms::Page.create!(title: 'Picture test', url_path: '/picture-test')
    picture = cms_page.widgets.create!(type: 'Cms::Picture', name: 'picture', human_name: 'Picture')
    visit edit_cms_page_path(cms_page)
    within('.nav-tabs') do
      click_link 'Media'
      click_link 'Picture'
    end
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'picture.jpg')
      File.binwrite(path, 'Invalid image')
      attach_file 'File to upload', path
      click_button 'Save & Edit'
      expect(page).to have_css('#alerts [role="alert"]', text: 'File contents and extension')
      expect(picture.reload.file).not_to be_attached

      bytes = Vips::Image.black(20, 10).jpegsave_buffer
      replacement = File.join(dir, 'replacement.jpg')
      File.binwrite(replacement, bytes)
      attach_file 'File to upload', replacement
      click_button 'Save & Edit'
      expect(page).to have_content('Successfully updated page')
      expect(picture.reload.file.download).to eq(bytes)
    ensure
      picture.file.purge
    end
  end

  scenario 'retains a replacement picture while correcting a duplicate page URL' do
    sign_in create(:administrator)
    record = Cms::Page.create!(title: 'Gallery', url_path: '/gallery-review', published: true, template: '{{photo}}')
    picture = record.widgets.create!(type: 'Cms::Picture', name: 'photo', human_name: 'Photo')
    old = Vips::Image.black(12, 14).pngsave_buffer
    picture.file.attach(io: StringIO.new(old), filename: 'old.png')
    Cms::Page.create!(title: 'Taken', url_path: '/taken')
    visit edit_cms_page_path(record)
    within('.nav-tabs') do
      click_link 'Media'
      click_link 'Photo'
    end
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'new.png')
      replacement = Vips::Image.black(5, 10).pngsave_buffer
      File.binwrite(path, replacement)
      attach_file 'File to upload', path
      click_link 'Meta'
      uncheck 'cms_page_automatic_url_alias'
      fill_in 'cms_page_url_path', with: '/taken'
      click_button 'Save & Edit'
      expect(page).to have_css('#alerts [role="alert"]', text: 'already been taken')
      expect(picture.reload.file.download).to eq(old)
      fill_in 'cms_page_url_path', with: '/new-gallery'
      click_button 'Save & Edit'
      expect(page).to have_content('Successfully updated page')
      expect(picture.reload.file.download).to eq(replacement)
    end
  ensure
    picture.file.purge if picture
  end
end
