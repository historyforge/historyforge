# frozen_string_literal: true

require 'rails_helper'

RSpec.describe PersonSearch do
  def people_queries
    queries = []
    capture = lambda do |*args|
      payload = args.last
      queries << payload[:sql] if ['Person Count', 'Person Load'].include?(payload[:name])
    end
    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') { yield }
    queries
  end

  it 'counts the full directory directly and pages by normalized name and ID without deduplication' do
    last = create(:person, first_name: 'Anne', middle_name: 'Beth', last_name: 'Drake')
    first = create(:person, first_name: 'Anne', middle_name: nil, last_name: 'Drake')
    second = create(:person, first_name: 'ANNE', middle_name: nil, last_name: 'drake')
    create(:person_name, person: first, first_name: 'Anne', last_name: 'Taylor')

    [nil, { '0' => { colId: 'name', sort: 'asc' } }].each do |sort|
      search = described_class.generate(params: { from: 1, to: 3, sort: })
      queries = people_queries do
        expect(search.total_records).to eq(3)
        expect(search.results.map(&:id)).to eq([second.id, last.id])
      end

      expect(queries.size).to eq(2)
      expect(queries.first.scan(/FROM "people"/).size).to eq(1)
      expect(queries.last).not_to match(/GROUP BY|DISTINCT/)
    end
  end

  it 'counts matching people once even when several names match' do
    person = create(:person, last_name: 'Brown')
    create(:person_name, person:, first_name: 'Ann', last_name: 'Bell')
    create(:person_name, person:, first_name: 'Anna', last_name: 'Bell')
    create(:person, last_name: 'Drake')
    search = described_class.generate(params: { s: { names_last_name_eq: 'Bell' } })

    expect(search.total_records).to eq(1)
    expect(search.results.map(&:matched_first_name)).to eq(%w[Ann Anna])
  end

  it 'applies locality and quick scopes to both the count and rows' do
    locality = create(:locality)
    resident = create(:person, localities: [locality])
    create(:census1910_record, person: resident, locality:)
    other = create(:person)

    Current.set(locality_id: locality.id) do
      search = described_class.generate
      expect(search.total_records).to eq(1)
      expect(search.results).to eq([resident])
    end

    search = described_class.generate(params: { scope: 'uncensused' })
    expect(search.total_records).to eq(1)
    expect(search.results).to eq([other])
  end
end
