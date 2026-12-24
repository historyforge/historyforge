# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building merge integrity', type: :request do
  include Devise::Test::IntegrationHelpers

  it 'preserves linked media, map annotations and formatted descriptions through the merge form' do
    editor = create(:builder)
    sign_in editor
    source = create(:building)
    target = create(:building, locality: source.locality, description: '<p><strong>Target description</strong></p>')
    shared_photo = photograph(editor, source, target)
    source_photo = photograph(editor, source)
    blob = source_photo.file.blob
    attachment = %(<action-text-attachment sgid="#{blob.attachable_sgid}"></action-text-attachment>)
    source.update!(description: "<p><em>Source description</em></p>#{attachment}")
    audio = Audio.create!(caption: 'Source audio', created_by: editor, buildings: [source])
    video = Video.create!(caption: 'Source video', created_by: editor, buildings: [source])
    narrative = Narrative.create!(story: 'Source narrative', sources: 'Atlas', created_by: editor, buildings: [source])
    shared_overlay = MapOverlay.create!(name: 'Shared atlas')
    source_overlay = MapOverlay.create!(name: 'Source atlas')
    duplicate_note = source.annotations.create!(map_overlay: shared_overlay, annotation_text: 'Matching map notes')
    target_note = target.annotations.create!(map_overlay: shared_overlay, annotation_text: 'Matching map notes')
    source_note = source.annotations.create!(map_overlay: source_overlay, annotation_text: 'Source map notes')

    post building_merges_path(target), params: { merge_id: source.id }

    expect(response).to redirect_to(building_path(target))
    expect(Building.exists?(source.id)).to be(false)
    target.reload
    expect(target.photos.ids).to contain_exactly(shared_photo.id, source_photo.id)
    expect(target.audios.ids).to eq([audio.id])
    expect(target.videos.ids).to eq([video.id])
    expect(target.narratives.ids).to eq([narrative.id])
    expect(target.annotations.ids).to contain_exactly(target_note.id, source_note.id)
    expect(Annotation.exists?(duplicate_note.id)).to be(false)
    expect(source_note.reload.annotation_text).to eq('Source map notes')
    body = Nokogiri::HTML.fragment(target.description.body.to_html)
    expect(body.css('strong').map(&:text)).to eq(['Target description'])
    expect(body.css('em').map(&:text)).to eq(['Source description'])
    expect(target.description.embeds.blobs).to contain_exactly(blob)
  end

  def photograph(creator, *buildings)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |image|
      Photograph.create!(created_by: creator, buildings:,
                         file: { io: image, filename: 'map.png', content_type: 'image/png' })
    end
  end
end
