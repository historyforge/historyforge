# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Person merge integrity', type: :request do
  include Devise::Test::IntegrationHelpers

  before do
    editor = create(:active_user)
    editor.add_role(Role.find_by(name: 'person record editor'))
    sign_in editor
  end

  it 'rejects a self-merge preview with feedback' do
    person = create(:person)

    get new_person_merge_path(person, merge_id: person.id)

    expect(response).to redirect_to(person_path(person))
    expect(flash[:error]).to eq('Choose two different people to merge.')
  end

  it 'rejects a self-merge submission without deleting, changing, or unlinking the person' do
    person = create(:person, description: 'Original biography')
    row = create(:census1910_record, person:)
    original_updated_at = person.reload.updated_at

    expect do
      post person_merges_path(person), params: { merge_id: person.id }
    end.not_to(change { [Person.count, AuditLog.count] })
    expect(response).to redirect_to(person_path(person))
    expect(flash[:error]).to eq('Choose two different people to merge.')
    expect(person.reload).to have_attributes(description: 'Original biography', updated_at: original_updated_at)
    expect(row.reload.person_id).to eq(person.id)
  end

  it 'allows a merge after warning about same-year census records' do
    source = create(:person)
    target = create(:person)
    source_row = create(:census1910_record, person: source)
    target_row = create(:census1910_record, person: target)

    get new_person_merge_path(target, merge_id: source.id)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.text).to include('they share same-year census records in 1910')

    post person_merges_path(target), params: { merge_id: source.id }
    expect(response).to redirect_to(person_path(target))
    expect(Person.exists?(source.id)).to be(false)
    expect(target.census1910_records.reload).to contain_exactly(source_row, target_row)
    expect(target.reload.ever_enslaved).to be(false)
  end

  it 'preserves the source’s recorded history of enslavement after a preview' do
    source = create(:person)
    target = create(:person)
    get new_person_merge_path(target, merge_id: source.id)
    expect(response).to have_http_status(:ok)
    form = response.parsed_body.at_css("form[action$='#{person_merges_path(target)}']")
    source_id = form.at_css('input[type="hidden"][name="merge_id"]')['value']

    source.update!(ever_enslaved: true)
    row = create(:census1910_record, person: source)

    post form['action'], params: { merge_id: source_id }

    expect(response).to redirect_to(person_path(target))
    expect(Person.exists?(source.id)).to be(false)
    expect(row.reload.person_id).to eq(target.id)
    expect(target.reload.ever_enslaved).to be(true)
  end
end
