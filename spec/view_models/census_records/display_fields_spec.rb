# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CensusRecords::DisplayFields do
  it 'formats the 1900 birth month and attendance without modifying the recorded values' do
    record = build(:census1900_record, birth_month: 2, attended_school: 3)
    fields = described_class.new(record)

    expect(fields.value(:birth_month)).to eq('February')
    expect(fields.value(:attended_school)).to eq('3 months')
    expect(record.birth_month).to eq(2)
    expect(record.attended_school).to eq(3)
  end

  it 'keeps the 1950 birth month code and distinguishes infants from unknown ages' do
    record = build(:census1950_record, birth_month: 2, age: 0)
    fields = described_class.new(record)

    expect(fields.value(:birth_month)).to eq(2)
    expect(fields.age).to eq('<1')

    record.age = 999
    expect(fields.age).to eq('Un.')
  end

  it 'returns a blank for fields absent from a schedule even when other schedules translate them' do
    fields = described_class.new(build(:census1850_record))

    expect(fields.value(:worker_class)).to be_nil
    expect(fields.value(:has_radio)).to be_nil
  end
end
