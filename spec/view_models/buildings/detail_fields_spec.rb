# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Buildings::DetailFields do
  it 'formats architect names in full-name order regardless of association order' do
    miller = Architect.new(name: 'William Henry Miller')
    smith = Architect.new(name: 'Jane Smith')

    [[miller, smith], [smith, miller]].each do |architects|
      building = Building.new(architects:)
      expect(described_class.new(building).architects).to eq('Jane Smith, William Henry Miller')
    end
  end
end
