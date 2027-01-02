# frozen_string_literal: true

require 'rails_helper'

RSpec.shared_context 'census search document writes' do
  let(:connection) { ApplicationRecord.connection }
  let(:source) { 'us_federal_1920' }
  let(:record) { create(:census1920_record, reviewed_at: Time.current, occupation: 'Teacher') }

  def documents
    connection.select_rows(<<~SQL)
      SELECT source_type, source_id, result_type, result_id
      FROM search_documents WHERE result_type <> 'person' ORDER BY source_type, source_id
    SQL
  end

  def matches?(term)
    connection.select_value(<<~SQL)
      SELECT search_vector @@ plainto_tsquery('english', #{connection.quote(term)})
      FROM search_documents WHERE source_type = '#{source}' AND source_id = #{record.id}
    SQL
  end
end

RSpec.describe GlobalSearch::DocumentWriter, 'document contents' do
  include_context 'census search document writes'

  it 'inserts reviewed and draft rows, updates changed terms and leaves identical tuples alone' do
    hidden = create(:census1920_record, reviewed_at: nil)
    # Simulate callback-free edits so this exercises the writer itself.
    connection.execute("DELETE FROM search_documents WHERE source_type = '#{source}' AND source_id = #{record.id}")
    described_class.refresh(source, ids: [record.id, hidden.id, record.id])
    expect(documents).to contain_exactly([source, record.id, source, record.id], [source, hidden.id, source, hidden.id])
    expect(matches?('teachers')).to be(true)
    tuple = "SELECT ctid::text FROM search_documents WHERE source_type = '#{source}' AND source_id = #{record.id}"
    expect { described_class.refresh(source, ids: [record.id]) }.not_to(change { connection.select_value(tuple) })

    record.update_columns(occupation: 'Blacksmith')
    described_class.refresh(source, ids: [record.id])
    expect(matches?('teachers')).to be(false)
    expect(matches?('blacksmith')).to be(true)
  end
end

RSpec.describe GlobalSearch::DocumentWriter, 'publication changes' do
  include_context 'census search document writes'

  it 'retains unpublished rows and removes destroyed rows, even when schedule IDs overlap' do
    earlier = create(:census1850_record, id: record.id, locality: record.locality, page_number: 1, line_number: 1,
                                         county: 'Tompkins', state: 'New York', first_name: 'Mary', last_name: 'Doe',
                                         family_id: '1', occupation: 'Tailor', reviewed_at: Time.current)
    other = create(:census1920_record, reviewed_at: Time.current)
    deleted = create(:census1920_record, reviewed_at: Time.current)
    old_source = earlier.census_definition.id
    described_class.refresh(old_source, ids: [earlier.id])
    described_class.refresh(source, ids: [record.id, other.id, deleted.id])
    expect(documents.size).to eq(4)

    record.update_columns(reviewed_at: nil)
    deleted.delete
    described_class.refresh(source, ids: [record.id, deleted.id])
    expect(documents).to contain_exactly([old_source, earlier.id, old_source, earlier.id],
                                         [source, other.id, source, other.id], [source, record.id, source, record.id])
    record.review!(create(:user))
    described_class.refresh(source, ids: [record.id])
    expect(documents).to include([source, record.id, source, record.id])
  end
end

RSpec.describe GlobalSearch::DocumentWriter, 'transaction boundaries' do
  include_context 'census search document writes'

  it 'rolls back an editorial change when PostgreSQL rejects its new vector' do
    described_class.refresh(source, ids: [record.id])
    expect do
      ApplicationRecord.transaction(requires_new: true) do
        connection.execute(<<~SQL)
          ALTER TABLE search_documents ADD CONSTRAINT reject_test_term
          CHECK (NOT (search_vector @@ plainto_tsquery('english', 'blacksmith')))
        SQL
        record.update!(occupation: 'Blacksmith')
      end
    end.to raise_error(ActiveRecord::StatementInvalid, /reject_test_term/)
    expect(record.reload.occupation).to eq('Teacher')
    expect(matches?('teacher')).to be(true)
  end
end

RSpec.describe GlobalSearch::DocumentWriter, 'savepoints' do
  include_context 'census search document writes'

  it 'discards a successful document refresh with its source savepoint' do
    described_class.refresh(source, ids: [record.id])
    count = "SELECT count(*) FROM search_documents WHERE source_type = '#{source}'"
    ApplicationRecord.transaction(requires_new: true) do
      record.destroy!
      expect(connection.select_value(count)).to eq(0)
      raise ActiveRecord::Rollback
    end
    expect(record.reload.occupation).to eq('Teacher')
    expect(connection.select_value(count)).to eq(1)
  end
end

RSpec.describe GlobalSearch::DocumentWriter, 'source keys' do
  it 'rejects unregistered types and malformed IDs and treats an empty list as no work' do
    expect { described_class.refresh('1920', ids: [1]) }.to raise_error(KeyError)
    expect { described_class.refresh('us_federal_1920', ids: [nil]) }.to raise_error(ArgumentError)
    expect { described_class.refresh('us_federal_1920', ids: nil) }.to raise_error(ArgumentError)
    expect { described_class.refresh('us_federal_1920', ids: []) }.not_to raise_error
  end

  it 'enforces the destination identity in PostgreSQL' do
    expect do
      ApplicationRecord.transaction(requires_new: true) do
        ApplicationRecord.connection.execute(<<~SQL)
          INSERT INTO search_documents (source_type, source_id, result_type, result_id, search_vector)
          VALUES ('us_federal_1920', 123, 'us_federal_1920', 124, ''::tsvector)
        SQL
      end
    end.to raise_error(ActiveRecord::StatementInvalid, /search_documents_destination/)
  end
end

RSpec.describe GlobalSearch::DocumentWriter, 'standalone calls' do
  self.use_transactional_tests = false

  it 'refuses to index outside the originating transaction' do
    expect { described_class.refresh('us_federal_1920', ids: [1]) }
      .to raise_error(ActiveRecord::ActiveRecordError, /inside the source transaction/)
  end
end
