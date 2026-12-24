# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Creating a person from a census record', type: :request do
  include Devise::Test::IntegrationHelpers

  %i[race sex].each do |field|
    it "reports a missing #{field} and leaves the census record unlinked" do
      sign_in create(:administrator)
      record = create(:census1880_record, locality: create(:locality), first_name: 'Beatrice', last_name: 'Brown',
                                         family_id: '1', page_number: 1, page_side: 'A', line_number: 1,
                                         relation_to_head: 'Head', sex: 'F', race: 'W', enum_dist: '1')
      record.update_column(field, nil)
      path = census_record_path(year: 1880, id: record.id)
      action = "#{path}/make_person"

      get path
      form = Nokogiri::HTML(response.body).at_css("form[action='#{action}'][method='post']")
      expect(form.at_css('input[name="_method"]')['value']).to eq('put')

      expect do
        post action, params: { _method: 'put' }, headers: { 'Referer' => path }
      end.not_to change(Person, :count)

      expect(response).to redirect_to(path)
      expect(flash[:error]).to include("#{field.to_s.humanize} can't be blank")
      expect(record.reload.person_id).to be_nil
    end
  end

  it 'creates a person and returns from the detail button to the same record' do
    sign_in create(:administrator)
    record = create(:census1910_record)
    path = census_record_path(year: 1910, id: record.id)
    get path
    action = make_person_census_record_path(year: 1910, id: record.id)
    expect(response.parsed_body.at_css("form[action='#{action}']")).to be_present

    expect { put action, headers: { 'Referer' => path } }.to change(Person, :count).by(1)
    expect(response).to redirect_to(path)
    expect(record.reload.person).to have_attributes(first_name: record.first_name, last_name: record.last_name)

    original = record.person
    expect { put action, headers: { 'Referer' => path } }.not_to change(Person, :count)
    expect(response).to redirect_to(path)
    expect(flash[:notice]).to eq('This census record is already linked to a person.')
    expect(record.reload.person).to eq(original)
  end

  it 'generates people for the first 100 matching rows and reports skipped and invalid records' do
    sign_in create(:administrator)
    locality = create(:locality)
    matching = 101.times.map do |index|
      create(:census1910_record, locality:, last_name: 'Smith', page_number: index / 50 + 1, line_number: index % 50 + 1)
    end
    existing = create(:person)
    matching[0].update_columns(person_id: existing.id)
    matching[1].update_columns(race: nil)
    outside = create(:census1910_record, locality:, last_name: 'Jones', page_number: 4)
    criteria = { s: { last_name_eq: 'Smith' }, sort: { '0' => { colId: 'id', sort: 'asc' } } }
    list = census_search_path(year: 1910, **criteria)

    expect do
      post bulk_person_match_census_records_path(year: 1910), params: { **criteria, to: 101 }, headers: { 'Referer' => list }
    end.to change(Person, :count).by(98)
    expect(response).to redirect_to(list)
    expect(matching[0].reload.person_id).to eq(existing.id)
    expect(matching[1].reload.person_id).to be_nil
    expect(matching.last.reload.person_id).to be_nil
    expect(outside.reload.person_id).to be_nil
    expect(flash[:error]).to eq(
      'Person records have been generated for 98 census records. 1 already linked. 1 failed validation.'
    )
  end
end
