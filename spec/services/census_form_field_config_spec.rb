# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CensusFormFieldConfig do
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
end
