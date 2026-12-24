# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Locality do
  it 'accepts an unset renumbering year and both endpoints of the address year range' do
    [nil, 1500, 2100].each do |year|
      expect(build(:locality, year_street_renumber: year)).to be_valid
    end
  end

  it 'rejects renumbering years immediately outside the address year range' do
    [1499, 2101].each do |year|
      locality = build(:locality, year_street_renumber: year)

      expect(locality).not_to be_valid
      expect(locality.errors.of_kind?(:year_street_renumber, :in)).to be(true)
    end
  end
end
