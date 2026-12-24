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

  it 'preserves dated and geographic address evidence added after preview while coalescing exact duplicates' do
    sign_in create(:builder)
    locality = create(:locality)
    source = create(:building, locality:)
    street = { house_number: '405', name: 'Quarry', prefix: nil, suffix: 'Rd' }
    current_address = { **street, city: 'Ithaca', postal_code: '14850', year: 1920 }
    target = create(:building, locality:, addresses: [build(:address, **current_address)])
    primary_id = target.primary_address.id

    get new_building_merge_path(target, merge_id: source.id)
    expect(response).to have_http_status(:ok)
    form = response.parsed_body.at_css("form[action$='#{building_merges_path(target)}']")
    source_id = form.at_css('input[type="hidden"][name="merge_id"]')['value']

    dated_address = source.addresses.create!(**current_address.merge(year: 1900))
    other_place = source.addresses.create!(**current_address.merge(city: 'Brooktondale'))
    other_postal_code = source.addresses.create!(**current_address.merge(postal_code: '14817'))
    duplicate = source.addresses.create!(**current_address)

    post form['action'], params: { merge_id: source_id }

    expect(response).to redirect_to(building_path(target))
    expect(Building.exists?(source.id)).to be(false)
    expect(target.reload.primary_address.id).to eq(primary_id)
    expect(dated_address.reload).to have_attributes(
      building_id: target.id, city: 'Ithaca', postal_code: '14850', year: 1900, is_primary: false
    )
    expect(other_place.reload).to have_attributes(building_id: target.id, city: 'Brooktondale', is_primary: false)
    expect(other_postal_code.reload).to have_attributes(building_id: target.id, postal_code: '14817', is_primary: false)
    expect(Address.exists?(duplicate.id)).to be(false)
    expect(target.addresses.where(street).pluck(:id)).to contain_exactly(
      primary_id, dated_address.id, other_place.id, other_postal_code.id
    )
  end

  it 'keeps construction and demolition years paired with the precision of the selected record' do
    sign_in create(:builder)
    source = create(:building, year_earliest: 1830, year_earliest_circa: false, year_latest: 1950, year_latest_circa: true)
    target = create(:building, locality: source.locality, year_earliest: nil, year_earliest_circa: true,
                               year_latest: 1940, year_latest_circa: false)

    post building_merges_path(target), params: { merge_id: source.id }

    expect(response).to redirect_to(building_path(target))
    expect(target.reload).to have_attributes(
      year_earliest: 1830, year_earliest_circa: false, year_latest: 1940, year_latest_circa: false
    )
  end

  it 'uses the source demolition date and its precision when the target has no date' do
    sign_in create(:builder)
    source = create(:building, year_latest: 1935, year_latest_circa: false)
    target = create(:building, locality: source.locality, year_latest: nil, year_latest_circa: true)

    post building_merges_path(target), params: { merge_id: source.id }

    expect(response).to redirect_to(building_path(target))
    expect(target.reload).to have_attributes(year_latest: 1935, year_latest_circa: false)
  end

  it 'carries a known demolition when neither record supplies the year' do
    sign_in create(:builder)
    source = create(:building, year_latest: nil, year_latest_circa: true)
    target = create(:building, locality: source.locality, year_latest: nil, year_latest_circa: false)

    post building_merges_path(target), params: { merge_id: source.id }

    expect(response).to redirect_to(building_path(target))
    expect(target.reload).to have_attributes(year_latest: nil, year_latest_circa: true)
  end

  def photograph(creator, *buildings)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |image|
      Photograph.create!(created_by: creator, buildings:,
                         file: { io: image, filename: 'map.png', content_type: 'image/png' })
    end
  end
end
