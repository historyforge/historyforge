# frozen_string_literal: true

require 'rails_helper'

RSpec.describe DataDictionary do
  describe '.field_from_label' do
    it 'resolves exact default and schedule-specific labels' do
      expect(described_class.field_from_label('First Name', 1920)).to eq('first_name')
      expect(described_class.field_from_label('Household No.', 1940)).to eq('family_id')
      expect(described_class.field_from_label('Family No.', 1940)).to eq('family_id')
    end

    it 'returns nil for an unrelated, wrong-schedule, or missing header' do
      expect(described_class.field_from_label('Ignored export note', 1920)).to be_nil
      expect(described_class.field_from_label('Household No.', 1920)).to be_nil
      expect(described_class.field_from_label(nil, 1920)).to be_nil
    end
  end

  it 'preserves the schedule-specific occupation columns and code hint' do
    occupation = { 1880 => 13, 1900 => 19, 1910 => 18, 1920 => 26, 1930 => 25, 1940 => 28 }
    occupation.each do |year, column|
      expect(described_class.column(:occupation, year)).to eq(column)
    end
    expect(described_class.column(:occupation_code, 1930)).to eq('D')
    expect(described_class.column(:occupation_code, 1940)).to eq('F')
    expect(described_class.column(:usual_occupation, 1940)).to eq(45)
    expect(described_class.hint(:occupation_code, 1930)).to include(
      'four-digit code', 'first two digits represent the occupation', 'second two represent the industry'
    )
  end
end
