# frozen_string_literal: true

require 'rails_helper'

RSpec.shared_context 'indexed Person evidence' do
  let(:connection) { ApplicationRecord.connection }
  let(:person) { create(:person, first_name: 'Ada', middle_name: 'June', last_name: 'March', sex: 'F') }

  def evidence(query)
    connection.select_rows(<<~SQL)
      SELECT source_type, source_id, result_type, result_id
      FROM search_documents
      WHERE search_vector @@ to_tsquery('simple', #{connection.quote(query)})
      ORDER BY source_type, source_id
    SQL
  end

  def person_ids(query)
    evidence(query).select { |row| row[2] == 'person' }.map(&:last).uniq
  end
end

RSpec.describe GlobalSearch::Documents::Person do
  include_context 'indexed Person evidence'

  it 'keeps the editorial name even when a legacy spelling lacks the middle name' do
    person.names.sole.update!(middle_name: nil, is_primary: nil)
    person.update!(pob: 'Ireland', description: 'Crafted violins', notes: 'Privateannotation')
    matches = evidence('ada:A & june:A & march:A & ireland:C & violin:D')
    expect(matches).to eq([['person', person.id, 'person', person.id]])
    expect(evidence('privateannotation')).to be_empty
    expect(evidence('ada & march').size).to eq(2)
    expect(person_ids('ada & march')).to eq([person.id])
    person.update!(middle_name: 'Marie', description: 'Painted portraits')
    expect(evidence('june | violin')).to be_empty
    expect(person_ids('marie & portrait')).to eq([person.id])
  end

  it 'rolls a nested change back with the editorial save' do
    person
    Person.transaction(requires_new: true) do
      person.update!(middle_name: 'Theresa', names_attributes: [{ first_name: 'Jane', last_name: 'Frost' }])
      expect(person_ids('frost')).to eq([person.id])
      raise ActiveRecord::Rollback
    end
    expect(evidence('theresa | frost')).to be_empty
    expect(evidence('june').size).to eq(2)
  end
end

RSpec.describe GlobalSearch::Documents::PersonName do
  include_context 'indexed Person evidence'

  it 'keeps spellings separate through nested addition, correction and removal' do
    person.update!(names_attributes: [{ first_name: 'Anna', last_name: 'Frost' }])
    name = person.names.find_by!(last_name: 'Frost')
    expect(evidence('anna:A & frost:A')).to eq([['person_name', name.id, 'person', person.id]])
    expect(evidence('ada & frost')).to be_empty
    person.update!(names_attributes: [{ id: name.id, first_name: 'Anne', last_name: 'Snow' }])
    expect(evidence('frost')).to be_empty
    expect(person_ids('anne & snow')).to eq([person.id])
    person.update!(names_attributes: [{ id: name.id, _destroy: '1' }])
    expect(evidence('snow')).to be_empty
    expect(person_ids('ada')).to eq([person.id])
  end

  it 'changes only the destination when a spelling moves, and removes dependent evidence on destroy' do
    other = create(:person)
    name = person.names.create!(first_name: 'Anna', last_name: 'Frost')
    name.update!(person: other)
    expect(evidence('anna & frost')).to eq([['person_name', name.id, 'person', other.id]])
    other.reload.destroy!
    expect(evidence('frost')).to be_empty
    expect(GlobalSearch::Maintenance.new.verify).to be_empty
  end
end

RSpec.describe 'Person search documents and Census evidence' do
  include_context 'indexed Person evidence'

  it 'indexes a generated Person and leaves the public appearance independently addressable' do
    census = create(:census1920_record, first_name: 'Eva', last_name: 'Drake', reviewed_at: Time.current)
    generated = census.reload.person
    expect(generated).to be_persisted
    expect(evidence('eva & drake')).to contain_exactly(
      ['us_federal_1920', census.id, 'us_federal_1920', census.id],
      ['person', generated.id, 'person', generated.id],
      ['person_name', generated.names.sole.id, 'person', generated.id]
    )
  end

  it 'redirects preferred and variant evidence to the surviving Person on merge' do
    source = create(:person, first_name: 'Ann', last_name: 'Green', description: 'Weaver')
    source.names.create!(first_name: 'Annie', last_name: 'Brown')
    People::Merge.call(source:, target: person)
    expect(person_ids('green')).to eq([person.id])
    expect(person_ids('brown')).to eq([person.id])
    expect(person_ids('weaver')).to eq([person.id])
    expect(GlobalSearch::Maintenance.new.verify).to be_empty
  end
end

RSpec.describe 'Person document maintenance' do
  include_context 'indexed Person evidence'

  it 'rebuilds each source independently, including mismatched destinations' do
    name = person.names.sole
    other = create(:person)
    connection.execute("DELETE FROM search_documents WHERE source_type = 'person' AND source_id = #{person.id}")
    connection.execute(<<~SQL)
      UPDATE search_documents SET result_id = #{other.id} WHERE source_type = 'person_name' AND source_id = #{name.id}
    SQL
    expect(GlobalSearch::Maintenance.new('person_name').rebuild).to eq(1)
    expect(evidence('june')).to eq([['person_name', name.id, 'person', person.id]])
    expect(GlobalSearch::Maintenance.new('person').rebuild).to eq(1)
    expect(evidence('june').size).to eq(2)
    expect(GlobalSearch::Maintenance.new.verify).to be_empty
  end

  it 'rejects a name row pointing to itself as a result' do
    expect do
      ApplicationRecord.transaction(requires_new: true) do
        connection.execute("INSERT INTO search_documents VALUES ('person_name', 1, 'person_name', 1, ''::tsvector)")
      end
    end.to raise_error(ActiveRecord::StatementInvalid, /search_documents_destination_v3/)
  end
end
