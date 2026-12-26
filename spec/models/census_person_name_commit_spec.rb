# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Person names from committed Census links', type: :model do
  self.use_transactional_tests = false

  before do
    @locality = create(:locality)
    @person = create(:person, first_name: 'Sophie', middle_name: 'June', last_name: 'Marsh', sex: 'F')
    @rows = []
  end

  after do
    @rows.reverse_each(&:destroy!)
    @person.destroy!
    AuditLog.where(loggable: @person).delete_all
    @locality.destroy!
  end

  it 'retains full census evidence and indexes only distinct first and last names' do
    primary = @person.names.sole
    link_row(1910, middle_name: 'J')
    link_row(1920, middle_name: 'June', name_suffix: 'Jr')
    link_row(1930, first_name: 'Sophia', middle_name: 'Anne', name_prefix: 'Dr', name_suffix: 'Jr')
    link_row(1940, first_name: 'Sophia', middle_name: 'A')

    person = @person.reload
    expect(person.name).to eq('Sophie June Marsh')
    expect(primary.reload).to have_attributes(name: 'Sophie June Marsh', is_primary: true)
    expect(person.names.count).to eq(2)
    expect(person.variant_names).to contain_exactly(
      have_attributes(name: 'Dr Sophia Anne Marsh Jr', searchable_name: 'Dr Sophia Anne Marsh Jr', is_primary: false)
    )
    expect(@rows.map { |row| row.reload.name }).to eq(
      ['Sophie J Marsh', 'Sophie June Marsh Jr', 'Dr Sophia Anne Marsh Jr', 'Sophia A Marsh']
    )
  end

  it 'includes a committed variant when the linked person already loaded its names' do
    @person.names.load
    expect(@person.variant_names).to be_empty

    row = create(:census1910_record, locality: @locality, sex: 'F', first_name: 'Sophia',
                                    middle_name: 'Anne', last_name: 'Marsh')
    @rows << row
    row.update!(person: @person)

    expect(@person.variant_names).to contain_exactly(
      have_attributes(name: 'Sophia Anne Marsh', searchable_name: 'Sophia Anne Marsh')
    )
  end

  def link_row(year, first_name: @person.first_name, **name)
    row = create(:"census#{year}_record", locality: @locality, first_name:,
                                         last_name: @person.last_name, sex: @person.sex, **name)
    @rows << row
    row.update!(person: @person.reload)
  end
end
