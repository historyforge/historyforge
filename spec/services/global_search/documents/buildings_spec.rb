# frozen_string_literal: true

require 'rails_helper'

RSpec.shared_context 'indexed building' do
  let(:primary) { build(:address, house_number: '12', prefix: 'E', name: 'Mill', suffix: 'St', city: 'Ithaca') }
  let(:building) { create(:building, name: 'Hawthorn Hall', addresses: [primary], notes: 'Confidential') }

  def matches(text)
    documents = GlobalSearch::Ranking.new(filter: 'building').visible_documents
    documents.where('search_vector @@ plainto_tsquery(?, ?)', 'simple', text)
             .pluck(:source_type, :source_id, :result_id)
  end
end

RSpec.describe GlobalSearch::Documents::Building do
  include_context 'indexed building'

  it 'publishes and withdraws the name and address together without rewriting the address' do
    building
    stored = SearchDocument.where(source_type: 'address', source_id: primary.id)
    tuple = stored.pick(Arel.sql('ctid::text'))
    expect(tuple).to be_present
    expect(matches('Hawthorn')).to be_empty
    expect(matches('Mill')).to be_empty
    building.review!(create(:user))
    expect(matches('Hawthorn Hall')).to eq([['building', building.id, building.id]])
    expect(matches('12 E Mill St Ithaca')).to eq([['address', primary.id, building.id]])
    expect(matches('Confidential')).to be_empty
    building.update!(name: 'Juniper House')
    expect(matches('Hawthorn')).to be_empty
    expect(matches('Juniper')).to eq([['building', building.id, building.id]])
    building.update!(reviewed_at: nil)
    expect(SearchDocument.where(result_type: 'building').pluck(:source_type)).to contain_exactly('address', 'building')
    expect(matches('Juniper')).to be_empty
    expect(matches('Mill')).to be_empty
    expect(stored.pick(Arel.sql('ctid::text'))).to eq(tuple)
  end
end

RSpec.describe GlobalSearch::Documents::Building, 'index failure' do
  include_context 'indexed building'

  it 'rolls back both source and index edits on a nested address indexing failure' do
    building.update!(reviewed_at: Time.current)
    ApplicationRecord.connection.execute(<<~SQL)
      ALTER TABLE search_documents ADD CONSTRAINT reject_address
      CHECK (source_type <> 'address' OR NOT (search_vector @@ 'badstreet'::tsquery))
    SQL
    expect do
      Buildings::Save.run(building, { name: 'Changed', addresses_attributes: [{ id: primary.id, name: 'Badstreet' }] })
    end.to raise_error(ActiveRecord::StatementInvalid, /reject_address/)
    expect(building.reload.name).to eq('Hawthorn Hall')
    expect(primary.reload.name).to eq('Mill')
    expect(matches('Mill')).to eq([['address', primary.id, building.id]])
    expect(GlobalSearch::Maintenance.new.verify).to be_empty
  end
end

RSpec.describe GlobalSearch::Documents::Address do
  include_context 'indexed building'

  it 'keeps historical addresses separate through nested creation, correction and removal' do
    old = { house_number: '73', name: 'Lake', year: 1890, city: 'Trumansburg' }
    building.update!(reviewed_at: Time.current, addresses_attributes: [old])
    previous = building.addresses.find_by!(year: 1890)
    expect(matches('73 Lake Trumansburg')).to eq([['address', previous.id, building.id]])
    expect(matches('73 Mill')).to be_empty
    expect(matches('12 Lake')).to be_empty
    building.update!(addresses_attributes: [{ id: previous.id, name: previous.name, city: 'Dryden' }])
    expect(previous.reload.city).to eq('Dryden')
    expect(matches('Trumansburg')).to be_empty
    expect(matches('Lake Dryden')).to eq([['address', previous.id, building.id]])
    building.update!(addresses_attributes: [{ id: previous.id, _destroy: '1' }])
    expect(matches('Lake')).to be_empty
    expect(matches('Mill')).to eq([['address', primary.id, building.id]])
  end
end

RSpec.describe GlobalSearch::Documents::Address, 'building merge' do
  include_context 'indexed building'

  it 'moves distinct addresses on merge, deletes duplicates and follows dependent destruction' do
    building.update!(reviewed_at: Time.current)
    source = create(:building, :reviewed, name: 'Former Hall', addresses: [primary.dup])
    old = source.addresses.create!(name: 'Quarry')
    Buildings::Merge.call(source:, target: building)
    expect(matches('Former')).to be_empty
    expect(matches('Mill')).to eq([['address', primary.id, building.id]])
    expect(matches('Quarry')).to eq([['address', old.id, building.id]])
    expect(GlobalSearch::Maintenance.new.verify).to be_empty
    building.reload.destroy!
    expect(SearchDocument.where(result_type: 'building')).to be_empty
  end
end

RSpec.describe GlobalSearch::Documents::Address, 'maintenance' do
  include_context 'indexed building'

  it 'repairs address ownership and a missing building independently' do
    building.update!(reviewed_at: Time.current)
    hidden = create(:building)
    SearchDocument.where(source_type: 'building', source_id: building.id).delete_all
    SearchDocument.where(source_type: 'address', source_id: primary.id).update_all(result_id: hidden.id)
    expect(matches('Mill')).to be_empty
    expect(GlobalSearch::Maintenance.new('address').rebuild).to eq(1)
    expect(matches('Mill')).to eq([['address', primary.id, building.id]])
    expect(matches('Hawthorn')).to be_empty
    expect(GlobalSearch::Maintenance.new('building').rebuild).to eq(1)
    expect(matches('Hawthorn')).to eq([['building', building.id, building.id]])
    expect(GlobalSearch::Maintenance.new.verify).to be_empty
  end

  it 'rejects a non-building destination in PostgreSQL' do
    building
    expect do
      ApplicationRecord.transaction(requires_new: true) do
        SearchDocument.where(source_type: 'address').update_all(result_type: 'address', result_id: primary.id)
      end
    end.to raise_error(ActiveRecord::StatementInvalid, /search_documents_destination_v3/)
  end
end
