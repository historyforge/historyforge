# frozen_string_literal: true

require 'rails_helper'

RSpec.shared_context 'Census document edits' do
  let(:reviewer) { create(:user) }
  let(:record) { create(:census1920_record, occupation: 'Teacher') }

  def matching_ids(term)
    connection = ApplicationRecord.connection
    connection.select_values(<<~SQL)
      SELECT source_id FROM search_documents
      WHERE source_type = 'us_federal_1920'
        AND search_vector @@ plainto_tsquery('english', #{connection.quote(term)})
    SQL
  end
end

RSpec.describe GlobalSearch::DocumentChange, 'publication' do
  include_context 'Census document edits'
  include CensusPublicationSettings

  def public_matches(term)
    GlobalSearch::Search.call(term, filter: 'us_federal_1920').hits.map(&:record)
  end

  it 'follows review, bulk correction, unpublication, republication and destruction' do
    set_census_publication(1920, public: true)
    expect(record).not_to be_reviewed
    expect(matching_ids('teacher')).to eq([record.id])
    expect(public_matches('teacher')).to be_empty
    BulkReview.call([record], reviewer:)
    expect(public_matches('teacher')).to eq([record])
    expect(matching_ids('teacher')).to eq([record.id])
    update = BulkUpdate.create!(user: reviewer, year: 1920, field: 'occupation', value_from: 'Teacher',
                                value_to: 'Smith')
    update.perform([record])
    expect(matching_ids('teacher')).to be_empty
    expect(matching_ids('smith')).to eq([record.id])
    record.update!(reviewed_at: nil)
    expect(public_matches('smith')).to be_empty
    record.review!(reviewer)
    expect(public_matches('smith')).to eq([record])
    expect(matching_ids('smith')).to eq([record.id])
    record.destroy!
    expect(matching_ids('smith')).to be_empty
  end
end

RSpec.describe GlobalSearch::DocumentChange, 'dirty tracking' do
  include_context 'Census document edits'

  it 'observes the persisted review even when an editor loaded a stale copy' do
    stale = Census1920Record.find(record.id)
    record.review!(reviewer)
    stale.update!(industry: 'School')
    expect(matching_ids('school')).to eq([record.id])
  end

  it 'does no index work for a no-op or an unrelated change' do
    record.review!(reviewer)
    queries = []
    observe = ->(event) { queries << event.payload[:sql] if event.payload[:sql].include?('search_documents') }
    ActiveSupport::Notifications.subscribed(observe, 'sql.active_record') do
      record.update!(reviewed_at: nil)
      record.save!
      record.update!(notes: 'Editorial note')
    end
    expect(queries).to be_empty
  end
end

RSpec.describe GlobalSearch::DocumentChange, 'schedule registration' do
  include CensusRegistryFixture

  it 'keeps a registered schedule without search fields out of the index even in a shared year' do
    register_state_census(year: 1920)
    federal = create(:census1920_record, reviewed_at: Time.current)
    state = create(:census1940_record, reviewed_at: Time.current, id: federal.id)
    state.destroy!
    rows = ApplicationRecord.connection.select_rows(<<~SQL)
      SELECT source_type, source_id FROM search_documents WHERE result_type <> 'person'
    SQL
    expect(rows).to eq([['us_federal_1920', federal.id]])
  end
end
