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

  it 'retains the preferred name and indexes distinct middle-name and suffix evidence once' do
    primary = @person.names.sole
    link_row(1910, middle_name: 'J')
    link_row(1920, middle_name: 'June', name_suffix: 'Jr')
    link_row(1930, middle_name: 'June', name_suffix: 'Jr')

    person = @person.reload
    expect(person.name).to eq('Sophie June Marsh')
    expect(primary.reload).to have_attributes(name: 'Sophie June Marsh', is_primary: true)
    expect(person.names.select(&:is_primary?)).to eq([primary])
    # The association's given-name and surname sort can put a variant before the preferred name.
    person.names.target.sort_by! { |name| name.is_primary? ? 1 : 0 }
    expect(person.variant_names).to contain_exactly(
      have_attributes(name: 'Sophie J Marsh', searchable_name: 'Sophie J Marsh', is_primary: false),
      have_attributes(name: 'Sophie June Marsh Jr', searchable_name: 'Sophie June Marsh Jr', is_primary: false)
    )
  end

  def link_row(year, **name)
    row = create(:"census#{year}_record", locality: @locality, first_name: @person.first_name,
                                         last_name: @person.last_name, sex: @person.sex, **name)
    @rows << row
    row.update!(person: @person.reload)
  end
end
