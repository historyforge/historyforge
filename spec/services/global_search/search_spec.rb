# frozen_string_literal: true

require 'rails_helper'

RSpec.describe GlobalSearch::Search, 'term matching' do
  include CensusPublicationSettings

  it 'mixes literal names and stemmed occupations without stemming names or matching across documents' do
    set_census_publication(1920, public: true)
    teacher = create(:census1920_record, last_name: 'Drake', occupation: 'Teacher', reviewed_at: Time.current)
    create(:person, first_name: 'Drake', last_name: 'Teacher')
    expect(described_class.call('Drake teachers').hits.map(&:record)).to eq([teacher])
    expect(described_class.call('Drakes teachers').hits).to be_empty
    person = create(:person, first_name: 'Will', last_name: 'Brown')
    person.names.create!(first_name: 'John', last_name: 'Smith')
    expect(described_class.call('Will Smith').hits).to be_empty
    expect(described_class.call('Will | Brown').hits.map(&:record)).to eq([person])
  end

  it 'parses punctuation as text, including apostrophes, without accepting query operators' do
    person = create(:person, first_name: 'Ada', last_name: "O'Brien")
    expect(described_class.call("Ada O'Brien").hits.map(&:record)).to eq([person])
    expect(described_class.call('Ada | missing:*').hits).to be_empty
  end
end

RSpec.describe GlobalSearch::Search, 'public access' do
  include CensusPublicationSettings

  it 'follows live schedule changes even for private schedules without rebuilding' do
    row = create(:census1920_record, occupation: 'Cooper', reviewed_at: Time.current)
    create(:census1920_record, occupation: 'Cooper')
    set_census_publication(1920, public: false, private: true)
    expect(described_class.call('Cooper').hits).to be_empty
    set_census_publication(1920, public: true)
    expect(described_class.call('Cooper').hits.map(&:record)).to eq([row])
    set_census_publication(1920, public: false)
    expect(described_class.call('Cooper').hits).to be_empty
  end

  it 'checks the owner of a matching address on every search' do
    building = create(:building, name: 'College')
    address = building.addresses.create!(name: 'Cayuga', house_number: '721')
    expect(described_class.call('721 Cayuga').hits).to be_empty
    building.update!(reviewed_at: Time.current)
    hit = described_class.call('721 Cayuga').hits.sole
    expect([hit.record, hit.source, hit.source_type]).to eq([building, address, 'address'])
    building.update!(reviewed_at: nil)
    expect(described_class.call('721 Cayuga').hits).to be_empty
  end
end

RSpec.describe GlobalSearch::Search, 'ranking' do
  it 'orders best evidence by weight, keeping one winning source and breaking ties by source ID' do
    weaker = create(:person, description: 'Mason')
    stronger = create(:person, pob: 'Mason')
    first = stronger.names.create!(first_name: 'Mason', last_name: 'Smith')
    stronger.names.create!(first_name: 'Mason', last_name: 'Jones')
    hits = described_class.call('Mason').hits
    expect(hits.map(&:record)).to eq([stronger, weaker])
    expect(hits.map(&:source)).to eq([first, weaker])
    expect(hits.first.score).to be > hits.last.score
  end

  it 'groups both within and across branches before paginating equal scores' do
    people = create_list(:person, 21, last_name: 'Frost')
    23.times { |i| people.first.names.create!(first_name: "Alias#{i}", last_name: 'Frost') }
    first = described_class.call('Frost')
    expect(first.total).to eq(21)
    expect(first.next_page).to eq(2)
    second = described_class.call('Frost', page: first.next_page)
    expect(second.next_page).to be_nil
    expect(first.hits.size).to eq(20)
    expect((first.hits + second.hits).map(&:source)).to eq(people)
    expect(described_class.call('Frost', page: 3).hits).to be_empty
  end
end

RSpec.describe GlobalSearch::Search, 'integrity' do
  include CensusPublicationSettings

  it 'checks live review status and fails visibly on a stale child destination' do
    set_census_publication(1920, public: true)
    row = create(:census1920_record, occupation: 'Bookbinder', reviewed_at: Time.current)
    row.update_columns(reviewed_at: nil)
    expect(described_class.call('Bookbinder').hits).to be_empty
    expect(described_class.call('Bookbinder', user: create(:administrator)).hits.sole.record).to eq(row)
    person = create(:person)
    spelling = person.names.create!(first_name: 'Archibald', last_name: 'Frost')
    spelling.update_columns(person_id: create(:person).id)
    expect { described_class.call('Archibald') }.to raise_error(described_class::UnavailableEvidence, /person_name/)
  end

  it 'distinguishes invalid requests from an empty result' do
    ['', '! &', "nul\0byte", 'x' * 201, 'word ' * 13].each do |query|
      expect { described_class.call(query) }.to raise_error(GlobalSearch::Terms::Invalid)
    end
    [0, -1, 2**63, 1.1, '1'].each do |page|
      expect { described_class.call('Ada', page:) }.to raise_error(GlobalSearch::Terms::Invalid)
    end
    expect(described_class.call('Nonexistent').hits).to be_empty
  end
end

RSpec.describe GlobalSearch::Search, 'child-only matches' do
  it 'keeps the twenty-first distinct child when the first destination has many addresses' do
    buildings = create_list(:building, 21, :reviewed)
    buildings.each { |building| building.addresses.create!(name: 'Willowbank') }
    23.times { buildings.first.addresses.create!(name: 'Willowbank') }
    first = described_class.call('Willowbank')
    expect(first.hits.map(&:record)).to eq(buildings.take(20))
    expect(first.total).to eq(21)
    expect(first.next_page).to eq(2)
    expect(described_class.call('Willowbank', page: 2).hits.sole.record).to eq(buildings.last)
  end

  it 'returns only reviewed photographs and stems description text' do
    photos = [nil, Time.current].map do |reviewed_at|
      Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
        Photograph.create!(reviewed_at:, caption: 'Quarry', description: 'Lifting stones', created_by: create(:user),
                           file: { io: file, filename: 'favicon.png', content_type: 'image/png' })
      end
    end
    expect(described_class.call('Quarry stone').hits.sole.record).to eq(photos.last)
  end
end

RSpec.describe GlobalSearch::Search, 'statement timeout' do
  self.use_transactional_tests = false

  it 'preserves a shorter timeout and reports real lock contention separately from an empty page' do
    ApplicationRecord.transaction do
      connection = ApplicationRecord.connection
      connection.execute('LOCK TABLE search_documents IN ACCESS EXCLUSIVE MODE')
      worker = Thread.new do
        ApplicationRecord.transaction do
          ApplicationRecord.connection.execute("SET LOCAL statement_timeout = '200ms'")
          expect { described_class.call('Quarry') }.to raise_error(described_class::TimedOut, /page 1/)
          expect(ApplicationRecord.connection.select_value('SHOW statement_timeout')).to eq('200ms')
        end
      end
      expect(worker.join(5)).to be_present
      worker.value
    ensure
      worker.kill.join if worker&.alive?
    end
  end
end

RSpec.describe GlobalSearch::Search, 'active statement timeout' do
  # Observe the live setting before ranking. A rolled-back savepoint
  # restores the caller's timeout even if the query used the wrong value.
  def timeout_during_search
    observed = []
    capture = lambda do |event|
      next unless event.payload[:name] == 'Tokenize public search'

      observed << event.payload.fetch(:connection).select_value('SHOW statement_timeout')
    end
    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
      expect(described_class.call('Quarry').hits).to be_empty
    end
    observed.sole
  end

  it 'runs spelling probes without JIT and restores the surrounding transaction setting' do
    connection = ApplicationRecord.connection
    observed = []
    capture = lambda do |event|
      next unless event.payload[:name] == 'Public spelling suggestions'

      observed << event.payload.fetch(:connection).select_value('SHOW jit')
    end
    ApplicationRecord.transaction do
      connection.execute('SET LOCAL jit = on')
      ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
        expect(described_class.call('Quarry').hits).to be_empty
      end
      expect(observed).to eq(['off'])
      expect(connection.select_value('SHOW jit')).to eq('on')
    end
  end

  it 'caps long and unlimited timeouts and respects tighter limits during the search' do
    ApplicationRecord.transaction do
      connection = ApplicationRecord.connection
      connection.execute("SET LOCAL statement_timeout = '8s'")
      expect(timeout_during_search).to eq('2s')
      expect(connection.select_value('SHOW statement_timeout')).to eq('8s')
      connection.execute("SET LOCAL statement_timeout = '200ms'")
      expect(timeout_during_search).to eq('200ms')
      connection.execute('SET LOCAL statement_timeout = 0')
      expect(timeout_during_search).to eq('2s')
      expect(connection.select_value('SHOW statement_timeout')).to eq('0')
    end
  end
end
