# frozen_string_literal: true

# == Schema Information
#
# Table name: photographs
#
#  id              :bigint           not null, primary key
#  created_by_id   :bigint
#  building_id     :bigint
#  description     :text
#  creator         :string
#  date_text       :string
#  date_start      :date
#  date_end        :date
#  location        :string
#  identifier      :string
#  notes           :text
#  latitude        :decimal(, )
#  longitude       :decimal(, )
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  reviewed_by_id  :bigint
#  reviewed_at     :datetime
#  date_type       :integer          default("year")
#  caption         :text
#  searchable_text :text
#
# Indexes
#
#  index_photographs_on_building_id     (building_id)
#  index_photographs_on_created_by_id   (created_by_id)
#  index_photographs_on_reviewed_by_id  (reviewed_by_id)
#

require 'rails_helper'
require 'vips'

RSpec.describe Photograph, type: :model do
  let(:photo) { described_class.new(caption: 'Canal warehouse', created_by: create(:active_user)) }
  let(:png) { Vips::Image.black(20, 10).pngsave_buffer }

  after do
    photo.file.purge if photo.file.attached?
  end

  it 'requires a file' do
    expect(photo).not_to be_valid
    expect(photo.errors[:file]).to be_present
  end

  it 'rejects unsupported content' do
    photo.file.attach(io: StringIO.new('not an image'), filename: 'notes.txt', content_type: 'text/plain')
    expect(photo).not_to be_valid
    expect(photo.errors[:file]).to be_present
  end

  it 'stores the original and produces a downloadable thumbnail' do
    photo.file.attach(io: StringIO.new(png), filename: 'warehouse.png', content_type: 'image/png')
    photo.save!
    photo.reload

    expect(photo.file.download).to eq(png)
    thumbnail = photo.file.variant(resize_to_limit: [5, 5]).processed
    image = Vips::Image.new_from_buffer(thumbnail.download, '')
    expect(image.width).to eq(5)
    expect(image.height).to be_between(2, 3)
  end
end
