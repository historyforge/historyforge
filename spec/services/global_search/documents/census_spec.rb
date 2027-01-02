# frozen_string_literal: true

require 'rails_helper'

RSpec.describe GlobalSearch::Documents::Census do
  include CensusPublicationSettings

  let(:definition) { CensusRegistry.find('us_federal_1920') }
  let(:documents) { described_class.new(definition).documents }
  let(:connection) { ApplicationRecord.connection }

  def rows(relation)
    connection.select_all(relation).to_a
  end

  it 'projects the same evidence regardless of review for a disabled schedule, a batch and a single edit' do
    set_census_publication(1920, public: false)
    first = create(:census1920_record, reviewed_at: Time.current)
    second = create(:census1920_record, reviewed_at: Time.current)
    hidden = create(:census1920_record, reviewed_at: nil)

    expect(CensusRecords::PublicAccess.new(definition).scope).to be_empty
    all = rows(documents).index_by { |row| row.fetch('source_id') }
    expect(all.keys).to contain_exactly(first.id, second.id, hidden.id)
    expect(all.fetch(first.id)).to include('source_type' => 'us_federal_1920',
                                           'result_type' => 'us_federal_1920', 'result_id' => first.id)
    batch = rows(documents.where(id: [second.id, hidden.id]))
    expect(batch).to contain_exactly(all.fetch(second.id), all.fetch(hidden.id))
    expect(rows(documents.where(id: first.id))).to eq([all.fetch(first.id)])
    expect(rows(documents.where(id: []))).to be_empty
  end
end

RSpec.describe GlobalSearch::Documents::Census, 'weighted public evidence' do
  let(:connection) { ApplicationRecord.connection }

  it 'matches public name, address, work and birthplace terms with their intended weights only' do
    record = create(:census1920_record, first_name: 'Daisy', middle_name: nil, last_name: 'Drake',
                                        street_house_number: '123', street_name: 'Lake', street_suffix: 'St',
                                        occupation: 'Teachers', industry: 'Schools', pob: 'New York',
                                        notes: 'Confidential', reviewed_at: Time.current)
    documents = described_class.new(record.census_definition).documents
    fields = CensusRecords::PublicFields.new(record).attributes
    expect(fields.keys).to include(:occupation, :industry, :pob)
    expect(fields.keys).not_to include(:notes)
    expect(record.street_address).to include('123 Lake St')

    result = connection.select_one(<<~SQL)
      SELECT search_vector @@ to_tsquery('simple', 'daisy:A & drake:A & 123:A & lake:A & teacher:B & school:B & york:C') AS matches,
             search_vector @@ to_tsquery('simple', 'confidential | teacher:A | york:B') AS excluded
      FROM (#{documents.where(id: record.id).to_sql}) AS evidence
    SQL
    expect(result).to eq('matches' => true, 'excluded' => false)
  end
end

RSpec.describe GlobalSearch::Documents::Census, 'schedule support' do
  let(:connection) { ApplicationRecord.connection }

  it 'retains occupational evidence on early schedules without industry or birthplace answers' do
    record = create(:census1850_record, locality: create(:locality), page_number: 1, line_number: 1,
                                        county: 'Tompkins', state: 'New York', first_name: 'John', last_name: 'Doe',
                                        family_id: '1', occupation: 'Blacksmith', reviewed_at: Time.current)
    projection = described_class.new(record.census_definition).documents
    expect(connection.select_value(<<~SQL)).to be(true)
      SELECT search_vector @@ to_tsquery('simple', 'john:A & doe:A & blacksmith:B')
      FROM (#{projection.where(id: record.id).to_sql}) AS evidence
    SQL
  end

  it 'resolves every federal projection against its real table' do
    CensusRegistry.all.select { |definition| definition.jurisdiction == 'us' }.each do |schedule|
      result = connection.select_all(described_class.new(schedule).documents.limit(0))
      expect(result.columns).to eq(%w[source_type source_id result_type result_id search_vector])
    end
  end

  it 'requires explicit support even when another schedule shares a year' do
    definition = CensusRegistry.find('us_federal_1920')
    expect { described_class.new(definition.with(id: 'us_ny_1920')) }.to raise_error(KeyError, /us_ny_1920/)
  end
end
