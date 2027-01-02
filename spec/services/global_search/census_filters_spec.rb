# frozen_string_literal: true

require 'rails_helper'

RSpec.shared_context 'public census interpretations' do
  include CensusPublicationSettings

  before { set_census_publication(1920, public: true) }

  def search(text, key = 'filters')
    described_class.call(text, filter: 'us_federal_1920', interpret: key)
  end

  def appearance(**attributes)
    create(:census1920_record, reviewed_at: Time.current, **attributes)
  end

  def expect_grid(page, *records)
    choice = page.selected
    grid = CensusRecordSearch.generate(definition: choice.definition, user: nil, params: { s: choice.filters.deep_dup })
    expect(page.hits.map(&:record)).to match_array(records)
    expect(grid.scoped.pluck(:id)).to match_array(records.map(&:id))
  end
end

RSpec.shared_context 'controlled census terms' do
  before do
    places = Vocabulary.find_or_create_by!(machine_name: 'pob') { |v| v.name = 'Places' }
    ['Italy', 'New York', 'York'].each { |name| places.terms.find_or_create_by!(name:) }
    languages = Vocabulary.find_or_create_by!(machine_name: 'language') { |v| v.name = 'Languages' }
    languages.terms.find_or_create_by!(name: 'Italian')
  end
end

RSpec.describe GlobalSearch::Search, 'origins' do
  include_context 'public census interpretations'
  include_context 'controlled census terms'

  it 'combines birthplace and a strict arrival boundary, excluding unknowns and unpublished rows' do
    early = appearance(pob: 'Italy', year_immigrated: 1899)
    [0, 998, 999, 1900, nil].each { |year| appearance(pob: 'Italy', year_immigrated: year) }
    appearance(pob: 'York', year_immigrated: 1899)
    create(:census1920_record, pob: 'Italy', year_immigrated: 1899)
    expect_grid(search('born in italy, immigrated before 1900'), early)
    expect_grid(search('born in Italy and immigrated before 1900'), early)
  end
end

RSpec.describe GlobalSearch::Search, 'adjective interpretations' do
  include_context 'public census interpretations'
  include_context 'controlled census terms'

  it 'joins adjective readings and explicit clauses without requiring a literal conjunction' do
    native = appearance(pob: 'Italy', sex: 'F')
    appearance(pob: 'Italy', sex: 'M')
    ['Italian and women', 'women and Italian'].each do |text|
      page = search(text, 'pob')
      expect(page.selected.reading.keywords).to be_empty
      expect_grid(page, native)
    end
    expect(search('Italian and Drake', 'pob').selected.reading.keywords).to eq('and Drake')
  end

  it 'keeps the four meanings of Italian distinct in 1920' do
    native = appearance(pob: 'Italy')
    father = appearance(pob_father: 'Italy')
    mother = appearance(pob_mother: 'Italy')
    speaker = appearance(mother_tongue: 'Italian')
    expect_grid(search('Italian', 'pob'), native)
    expect_grid(search('Italian', 'pob_father'), father)
    expect_grid(search('Italian', 'pob_mother'), mother)
    expect_grid(search('Italian', 'mother_tongue'), speaker)
    expect_grid(search('father born in Italy'), father)
    expect_grid(search('mother tongue Italian'), speaker)
  end
end

RSpec.describe GlobalSearch::Search, 'census keywords' do
  include_context 'public census interpretations'
  include_context 'controlled census terms'

  it 'keeps remaining keywords on the same appearance as the controlled multiword place' do
    row = appearance(pob: 'New York', last_name: 'Drake')
    appearance(pob: 'York', last_name: 'Drake')
    appearance(pob: 'New York', last_name: 'Smith')
    page = search('Drake born in New York')
    expect(page.selected.label).to include('Birthplace = New York', 'Keywords “Drake”')
    expect(page.hits.map(&:record)).to eq([row])
  end
end

RSpec.describe GlobalSearch::Search, 'census criteria' do
  include_context 'public census interpretations'

  it 'matches either work description within a single row, with the same outer criteria' do
    one = appearance(occupation: 'School Teacher', sex: 'F')
    two = appearance(occupation: 'Music Teacher', industry: 'High School', sex: 'F')
    appearance(occupation: 'School Teacher', sex: 'M')
    appearance(occupation: 'Teacher', industry: 'College', sex: 'F')
    appearance(occupation: 'Cook', industry: 'School', sex: 'F')
    expect_grid(search('female school teachers'), one, two)
    expect_grid(search('occupation teacher industry school'), two)
  end

  it 'uses the recorded age, year, surname and street with valid numeric bounds' do
    row = appearance(age: 46, year_immigrated: 1902, street_name: 'State', last_name: 'Drake')
    appearance(age: 999, year_immigrated: 1930)
    appearance(age: 30, year_immigrated: 1900)
    expect_grid(search('over 30'), row)
    expect_grid(search('immigrated after 1900'), row)
    expect_grid(search('1920 census surname Drake street State aged 46'), row)
  end
end

RSpec.describe GlobalSearch::Search, 'unsupported criteria' do
  include_context 'public census interpretations'

  it 'rejects invalid, unsupported and disabled selections' do
    ['age 999', 'born in 1890', '1910 census teachers', 'women OR men', 'not teachers', 'age 5 age 6'].each do |text|
      expect { search(text) }.to raise_error(GlobalSearch::Terms::Invalid)
    end
    expect(described_class.call('teachers', filter: 'person').options).to be_empty
    set_census_publication(1920, public: false, private: true)
    expect { search('teachers') }.to raise_error(GlobalSearch::Terms::Invalid)
  end
end

RSpec.shared_context 'public schedule proposals' do
  include CensusPublicationSettings
  include_context 'controlled census terms'

  def proposals(text)
    described_class.options(GlobalSearch::Phrases.new(text).call, GlobalSearch::Ranking.new)
  end

  def predicate_keys(filters)
    filters.except('g', 'm').keys + filters.fetch('g', {}).values.flat_map { |group| predicate_keys(group) }
  end

  # Independent expectations from the schedule forms. Supplemental
  # questions in 1940 and 1950 are conditional and cannot be offered.
  def eligible_years
    all = [1850, 1860, 1870, 1880, 1900, 1910, 1920, 1930, 1940, 1950]
    { 'women aged over 30' => all, 'school teachers' => all, 'surname Drake' => all,
      'forename Daisy' => all, 'street State' => all, 'immigrated before 1900' => [1900, 1910, 1920, 1930],
      'naturalized in 1900' => [1920], 'born in 1850' => [1900],
      'occupation teacher industry school' => [1900, 1910, 1920, 1930, 1940, 1950] }
  end

  before { CensusRegistry.all.each { |definition| set_census_publication(definition.year, public: true) } }
end

RSpec.describe GlobalSearch::CensusFilters, 'public grid contracts' do
  include_context 'public schedule proposals'

  it 'offers each interpretation on precisely the applicable schedules' do
    eligible_years.each do |text, years|
      expect(proposals(text).map { |option| option.definition.year }).to match_array(years), text
    end
    by_reading = proposals('Italian').group_by { |option| option.reading.key }
    parents = [1880, 1900, 1910, 1920, 1930]
    expect(by_reading.transform_values { |items| items.map { |item| item.definition.year }.sort }).to eq(
      'pob' => [1850, 1860, 1870, 1880, 1900, 1910, 1920, 1930, 1940, 1950],
      'pob_father' => parents, 'pob_mother' => parents, 'mother_tongue' => [1910, 1920, 1930],
      'language_spoken' => [1910]
    )
  end

  it 'emits comparisons supported by the actual grid on each eligible schedule' do
    choices = (eligible_years.keys + ['Italian']).flat_map { |text| proposals(text) }
    choices.group_by(&:definition).each do |definition, options|
      fields = CensusFiltersGenerator.generate(Jbuilder.new, definition.form_fields).attributes!
      supported = fields.values.flat_map { |field| field.fetch('scopes', {}).keys }
      expect(options.flat_map { |option| predicate_keys(option.filters) } - supported).to be_empty
    end
  end
end
