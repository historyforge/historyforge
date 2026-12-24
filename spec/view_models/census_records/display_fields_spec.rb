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

  it 'keeps recorded dollar amounts numeric while recognizing unknown property values' do
    fields = described_class.new(build(:census1860_record, home_value: 999, personal_value: -1))

    expect(fields.value(:home_value)).to eq(999)
    expect(fields.value(:personal_value)).to eq('Un.')
  end

  it 'uses the record type to display affirmative booleans and leave other values blank' do
    record = build(:census1940_record, institutional_work: true, private_work: false, public_work: nil)
    fields = described_class.new(record)

    expect(fields.value(:institutional_work)).to eq('Yes')
    expect(fields.value(:private_work)).to be_nil
    expect(fields.value(:public_work)).to be_nil
  end

  it 'translates coded fields while respecting the schedule’s recorded-code exceptions' do
    record = build(:census1940_record, sex: 'F', no_work_reason: 'H')
    fields = described_class.new(record)
    later = described_class.new(build(:census1950_record, worker_class: 'P', last_worker_class: 'P'))

    expect(fields.value(:sex)).to eq('Female')
    expect(fields.value(:no_work_reason)).to eq('H')
    expect(later.value(:worker_class)).to eq(Translator.option(:worker_class, 'P'))
    expect(later.value(:last_worker_class)).to eq('P')

    record.sex = nil
    expect(fields.value(:sex)).to eq('')
  end
end
