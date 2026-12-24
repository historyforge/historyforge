# frozen_string_literal: true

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
