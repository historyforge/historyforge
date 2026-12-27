# frozen_string_literal: true

# == Schema Information
#
# Table name: addresses
#
#  id           :bigint           not null, primary key
#  building_id  :bigint           not null
#  is_primary   :boolean          default(FALSE)
#  house_number :string
#  prefix       :string
#  name         :string
#  suffix       :string
#  city         :string
#  postal_code  :string
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  year         :integer
#
# Indexes
#
#  index_addresses_on_building_id  (building_id)
#

require 'rails_helper'

RSpec.describe Address do
  it 'accepts an undated address and both endpoints of the historical year range' do
    [nil, 1500, 2100].each do |year|
      expect(build(:address, building: build(:building), year:)).to be_valid
    end
  end

  it 'rejects years immediately outside the historical range' do
    [1499, 2101].each do |year|
      address = build(:address, building: build(:building), year:)

      expect(address).not_to be_valid
      expect(address.errors.of_kind?(:year, :in)).to be(true)
    end
  end
end
