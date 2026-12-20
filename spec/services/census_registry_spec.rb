# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CensusRegistry do
  let(:federal_censuses) do
    [
      [1850, 6, 1, 'eighteen_fifty'],
      [1860, 6, 1, 'eighteen_sixty'],
      [1870, 6, 1, 'eighteen_seventy'],
      [1880, 6, 1, 'eighteen_eighty'],
      [1900, 6, 1, 'nineteen_aught'],
      [1910, 4, 15, 'nineteen_ten'],
      [1920, 1, 1, 'nineteen_twenty'],
      [1930, 4, 1, 'nineteen_thirty'],
      [1940, 4, 1, 'nineteen_forty'],
      [1950, 4, 1, 'nineteen_fifty']
    ]
  end

  it 'lists the ten federal censuses in chronological order with their reference dates' do
    expect(described_class.all.map(&:year)).to eq(federal_censuses.map(&:first))
    expect(described_class.years_for_jurisdiction(:us)).to eq(federal_censuses.map(&:first))
    expect(CensusYears::YEARS).to eq(federal_censuses.map(&:first))
    expect(CensusYears::YEARS_IN_WORDS).to eq(federal_censuses.map(&:last))

    federal_censuses.each do |year, month, day, words|
      definition = described_class.find("us_federal_#{year}")

      expect(definition).to have_attributes(
        jurisdiction: 'us', year: year, reference_date: Date.new(year, month, day),
        name: "#{year} US Federal Census", year_in_words: words
      )
      expect(described_class.for_jurisdiction('us', year)).to eq(definition)
      expect(described_class.for_year(year)).to eq([definition])
    end
  end

  it 'resolves existing census models, form fields, associations, and route keys' do
    federal_censuses.each do |year,|
      definition = described_class.find("us_federal_#{year}")
      model = Object.const_get("Census#{year}Record")
      form_fields = Object.const_get("Census#{year}FormFields")
      association = :"census#{year}_records"

      expect(definition).to have_attributes(
        model: model, form_fields: form_fields, association_name: association, route_key: association.to_s
      )
      expect(Person.reflect_on_association(association).klass).to eq(model)
      expect(model.model_name.route_key).to eq(definition.route_key)
      expect(form_fields.census_record_class).to eq(model)
      expect(described_class.for_model(model)).to eq(definition)
      expect(described_class.for_form_fields(form_fields)).to eq(definition)
    end

    expect(described_class.for_model(Census1940Record.new)).to eq(described_class.find('us_federal_1940'))
  end

  it 'preserves legacy federal year lookups' do
    federal_censuses.each do |year,|
      definition = described_class.find("us_federal_#{year}")

      expect(described_class.legacy_federal(year)).to eq(definition)
      expect(CensusYears.class_for(year.to_s)).to eq(definition.model)
      expect(CensusRecord.for_year(year.to_s)).to eq(definition.model)
      expect(CensusYears.form_fields_for(year.to_s)).to eq(definition.form_fields)
    end

    expect(CensusYears.class_for(1890)).to be_nil
    expect { CensusRecord.for_year(1890) }.to raise_error(NameError)
  end

  it 'returns missing results for an unregistered census' do
    expect(described_class.find('us_federal_1890')).to be_nil
    expect(described_class.for_jurisdiction('us', 1890)).to be_nil
    expect(described_class.years_for_jurisdiction('unregistered')).to be_empty
    expect(described_class.for_year(1890)).to be_empty
    expect(described_class.legacy_federal(1890)).to be_nil
    expect(described_class.for_model(Person)).to be_nil
    expect(described_class.for_form_fields(CensusFormFieldConfig)).to be_nil
  end

  it 'distinguishes same-year censuses by ID, jurisdiction, and legacy federal lookup' do
    federal = described_class.find('us_federal_1940')
    local = CensusDefinition.new(
      id: 'us_example_1940', jurisdiction: 'us_example', year: 1940,
      reference_date: Date.new(1940, 5, 1), name: '1940 Example Census',
      model_name: 'ExampleCensusRecord', association_name: :example_census_records,
      form_fields_name: 'ExampleCensusFormFields', route_key: 'example_census_records', year_in_words: nil
    )
    earlier_federal = described_class.find('us_federal_1930')
    registry = described_class.new([local, federal, earlier_federal])

    expect(registry.for_year(1940)).to eq([federal, local])
    expect(registry.find('us_example_1940')).to eq(local)
    expect(registry.find('us_federal_1940')).to eq(federal)
    expect(registry.for_jurisdiction('us_example', 1940)).to eq(local)
    expect(registry.for_jurisdiction('us', 1940)).to eq(federal)
    expect(registry.years_for_jurisdiction('us')).to eq([1930, 1940])
    expect(registry.years_for_jurisdiction('us_example')).to eq([1940])
    expect(registry.legacy_federal(1940)).to eq(federal)
  end

  it 'rejects duplicate permanent identifiers' do
    definition = described_class.find('us_federal_1940')

    expect { described_class.new([definition, definition]) }.to raise_error(ArgumentError, /us_federal_1940/)
  end
end
