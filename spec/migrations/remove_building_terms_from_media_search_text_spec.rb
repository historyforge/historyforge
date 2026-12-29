# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'RemoveBuildingTermsFromMediaSearchText' do
  let(:migration) do
    ActiveRecord::Base.connection_pool.migration_context.migrations.index_by(&:name).fetch('RemoveBuildingTermsFromMediaSearchText')
  end

  it 'removes stored building names and addresses, including terms from disconnected buildings' do
    editor = create(:administrator)
    address = build(:address, name: 'Brickyard', house_number: '14')
    building = create(:building, name: 'Old Textile Works', addresses: [address])
    person = create(:person, first_name: 'Avery', last_name: 'Morgan')
    person.names.create!(first_name: 'Avery', last_name: 'Reed')
    attributes = { created_by: editor, buildings: [building], people: [person], notes: 'Staff interviews' }
    media_attributes = attributes.merge(caption: 'History of local industry', location: 'New York')
    photo = Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(**media_attributes, file: { io: file, filename: 'favicon.png', content_type: 'image/png' })
    end
    audio = Audio.create!(**media_attributes)
    video = Video.create!(**media_attributes)
    narrative = create(:narrative, **attributes, story: '<p>Memories of the factory</p>',
                                   sources: '<p>Community archive</p>', date_text: 'June 1950')
    media_text = 'History of local industry | New York | Staff interviews | Avery Morgan | Avery Reed'
    narrative_text = 'Memories of the factory | Community archive | June 1950 | ' \
                     'Staff interviews | Avery Morgan | Avery Reed'
    expected_text = { photo => media_text, audio => media_text, video => media_text, narrative => narrative_text }

    expected_text.each do |asset, text|
      expect(asset.reload.searchable_text).to eq(text)
      asset.update_columns(searchable_text: [text, building.name, address.address].join(' | '))
    end
    audio.buildings.delete(building)
    timestamps = expected_text.keys.to_h { |asset| [asset, asset.reload.updated_at] }

    expect(DetailPages::SharedDependencies).not_to receive(:media_changed)
    ActiveRecord::Migration.suppress_messages { migration.migrate(:up) }

    expected_text.each do |asset, text|
      expect(asset.reload).to have_attributes(searchable_text: text, updated_at: timestamps.fetch(asset))
    end
    expect(photo.buildings).to contain_exactly(building)
    expect(audio.buildings).to be_empty
  end
end
