# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CensusFormFieldConfig do
  it 'includes summary fields by default and excludes explicit opt-outs and dividers' do
    config = Class.new(described_class)
    config.input :default_field
    config.input :excluded_field, summary: false
    config.input :included_field, summary: true
    config.divider :section, 'Section', summary: true

    expect(config.summary_fields).to eq(%i[default_field included_field])
  end

  it 'keeps identity, attribution and review metadata out of transcription and carry-forward fields' do
    metadata = %i[id created_at updated_at created_by_id reviewed_by_id reviewed_at searchable_name sortable_name]

    CensusYears.each do |year|
      config = "Census#{year}FormFields".constantize
      expect(config.editable_fields & metadata).to be_empty
    end
    expect(NextCensusRecordAttributes::PREFILL_FIELDS & metadata).to be_empty
  end

  it 'uses the field definitions for each census year' do
    expect(Census1910FormFields.editable_fields).to include(:dwelling_number, :language_spoken)
    expect(Census1950FormFields.editable_fields).to include(:institution_name, :hours_worked)
    expect(Census1950FormFields.editable_fields).not_to include(:dwelling_number, :language_spoken)
  end

  it 'keeps search fields independent of section labels' do
    config = Census1910FormFields
    filters_before = CensusFiltersGenerator.generate(Jbuilder.new, config).attributes!
    columns_before = CensusFieldListGenerator.generate(config)

    allow(config).to receive(:options_for).and_wrap_original do |original, field|
      options = original.call(field)
      options[:as] == :divider ? options.merge(label: "Renamed #{field}") : options
    end

    expect(CensusFiltersGenerator.generate(Jbuilder.new, config).attributes!).to eq(filters_before)
    expect(CensusFieldListGenerator.generate(config)).to eq(columns_before)
  end
end
