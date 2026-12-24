# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census record forms', type: :request do
  include Devise::Test::IntegrationHelpers

  it 'creates a transcription and carries family and address fields to the next form' do
    transcriber = create(:census_taker)
    locality = create(:locality)
    building = create(:building, locality:)
    sign_in transcriber

    post census1910_records_path, params: {
      then: 'family',
      census_record: {
        first_name: 'Clara', last_name: 'Bell', county: 'Tompkins', page_number: 3, page_side: 'A',
        line_number: 4, enum_dist: 12, locality_id: locality.id, building_id: building.id,
        family_id: 15, dwelling_number: 8, relation_to_head: 'Head', language_spoken: 'English', age: 'nil'
      }
    }

    record = Census1910Record.find_by!(first_name: 'Clara', last_name: 'Bell')
    expect(record).to have_attributes(created_by: transcriber, reviewed_at: nil, age: nil, language_spoken: 'English')
    expect(response).to have_http_status(:redirect)

    follow_redirect!
    expect(response).to have_http_status(:ok)
    form = Nokogiri::HTML(response.body)
    expect(form.css('[name="census_record[building_id]"]').sole.name).to eq('select')
    expect(form.at_css('#building_id option[selected]')['value']).to eq(building.id.to_s)
    { last_name: 'Bell', dwelling_number: '8', line_number: '5' }.each do |field, value|
      expect(form.at_css("input[name='census_record[#{field}]']")['value']).to eq(value)
    end
  end

  it 'opens a new form from a readable Census source without copying the person or review' do
    sign_in create(:census_taker)
    source = create(:census1910_record, person: create(:person), reviewed_at: Time.current, line_number: 4)
    path = new_census_record_path(year: 1910, source_id: source.id, continuation: 'family')

    expect { get path }.not_to change(Census1910Record, :count)
    expect(response).to have_http_status(:ok)
    form = response.parsed_body
    expect(form.at_css('#census_record_last_name')['value']).to eq(source.last_name)
    expect(form.at_css('#census_record_line_number')['value']).to eq('5')
    expect(form.at_css('input[name="census_record[person_id]"]')).to be_nil
    expect(form.at_css('input[name="census_record[reviewed_at]"]')).to be_nil
  end

  it 'requires create permission and read access to the continuation source' do
    source = create(:census1910_record)
    path = new_census_record_path(year: 1910, source_id: source.id, continuation: 'family')
    get path
    expect(response).to redirect_to(root_path)

    user = create(:census_taker)
    sign_in user
    ability = Ability.new(user)
    ability.cannot :read, Census1910Record, id: source.id
    allow_any_instance_of(CensusRecords::MainController).to receive(:current_ability).and_return(ability)
    get path
    expect(response).to redirect_to(root_path)
  end

  it 'maintains manual person matching from a person page for a census taker who edits people' do
    user = create(:census_taker)
    user.add_role Role.find_by(name: 'person record editor')
    person = create(:person)
    record = create(:census1910_record, created_by: user, age: 34)
    sign_in user

    patch census1910_record_path(record), params: { context: 'person', census_record: { person_id: person.id } }

    expect(response).to redirect_to(person)
    expect(record.reload).to have_attributes(person:, created_by: user, reviewed_at: nil)
    expect(person.reload.birth_year).to eq(1876)
  end

  it 'saves a relation to head using the existing vocabulary capitalization' do
    transcriber = create(:census_taker)
    record = create(:census1910_record, created_by: transcriber)
    vocabulary = Vocabulary.by_name(:relation_to_head)
    vocabulary.terms.find_or_create_by!(name: 'Hired Man')
    sign_in transcriber

    patch census1910_record_path(record), params: { census_record: { relation_to_head: 'Hired man' } }

    expect(response).to have_http_status(:redirect)
    expect(record.reload.relation_to_head).to eq('Hired Man')
  end
end
