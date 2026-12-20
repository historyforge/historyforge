# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census bulk updates', type: :request do
  let(:user) { create(:administrator) }
  let(:bulk_update) { BulkUpdate.create!(user: user, year: 1920, field: 'family_id') }
  let(:changes) { { field: 'family_id', value_from: '1', value_to: '2' } }

  before do
    post user_session_path, params: { user: { email: user.email, password: 'b1g_sekrit' } }
  end

  it 'opens an old bulk update link on the canonical edit page' do
    get "/census/1920/bulk/#{bulk_update.id}/edit?ref=bulk"

    expect(response).to have_http_status(:moved_permanently)
    expect(response).to redirect_to(edit_census_bulk_path(year: 1920, id: bulk_update.id, ref: 'bulk'))
  end

  it 'preserves the candidate pool and accepts forms opened on legacy bulk update URLs' do
    matching = create(:census1920_record, last_name: 'Smith')
    other = create(:census1920_record, last_name: 'Jones')
    criteria = { 's' => { 'last_name_eq' => 'Smith' }, 'locality_id' => nil }
    search = BulkUpdate.search_verifier.generate([user.id, 1920, criteria])
    query = { search: }.to_query

    get "/census/1920/bulk/new?#{query}"
    expect(response).to have_http_status(:moved_permanently)
    expect(response.location).to end_with("/census/us/1920/bulk/new?#{query}")

    post "/census/1920/bulk?#{query}", params: { bulk_update: { field: 'family_id' } }
    update = BulkUpdate.find_by!(user:, year: 1920, field: 'family_id')
    expect(update.search_criteria).to eq(criteria)
    expect(response).to redirect_to(edit_census_bulk_path(year: 1920, id: update.id))

    legacy_path = "/census/1920/bulk/#{update.id}"
    canonical_path = census_bulk_path(year: 1920, id: update.id)
    patch legacy_path, params: { bulk_update: changes }
    expect(response).to have_http_status(:unprocessable_content)
    form = Nokogiri::HTML(response.body).at_css('form#edit_census_record')
    expect(form['action']).to eq(canonical_path)
    expect(matching.reload.family_id).to eq('1')

    patch legacy_path, params: { bulk_update: changes.merge(confirm: '1', preview_token: preview_token) }
    expect(response).to redirect_to(canonical_path)
    expect(matching.reload.family_id).to eq('2')
    expect(other.reload.family_id).to eq('1')
    expect(update.records.reload.map(&:record)).to eq([matching])
  end

  it 'shows nested OR filters together in the candidate pool' do
    bulk_update.update!(search_criteria: {
      s: { g: { '0' => { m: 'or', last_name_eq: 'Smith', first_name_eq: 'John' } } }
    })

    get edit_census_bulk_path(year: 1920, id: bulk_update.id)

    expect(response).to have_http_status(:ok)
    candidate_filters = Nokogiri::HTML(response.body).css('section[aria-labelledby="bulk-update-scope"] li')
    expect(candidate_filters.map(&:text)).to include(/\A\(Last Name equals Smith or First Name equals John\)\z/i)
  end

  it 'previews matches without changing records, then updates only matches when confirmed' do
    matching = create(:census1920_record)
    other = create(:census1920_record, family_id: '9')
    path = census_bulk_path(year: 1920, id: bulk_update.id)

    patch path, params: { bulk_update: changes }
    expect(response).to have_http_status(422)
    expect(response.body).to include('Confirm that you want to update 1 record.')
    expect(matching.reload.family_id.to_s).to eq('1')
    expect(bulk_update.records).to be_empty

    patch path, params: { bulk_update: changes.merge(confirm: '1', preview_token: preview_token) }
    expect(response).to redirect_to(path)
    expect(matching.reload.family_id.to_s).to eq('2')
    expect(other.reload.family_id.to_s).to eq('9')
    expect(bulk_update.records.reload.map(&:record)).to eq([matching])
  end

  it 'requires a new preview when the matching record changes but the count stays the same' do
    bulk_update.update!(search_criteria: { s: { last_name_eq: 'Smith' }, locality_id: nil })
    original = create(:census1920_record, last_name: 'Smith', reviewed_at: Time.current)
    replacement = create(:census1920_record, last_name: 'Jones', reviewed_at: Time.current)
    path = census_bulk_path(year: 1920, id: bulk_update.id)

    patch path, params: { bulk_update: changes }
    expect(response).to have_http_status(422)
    expect(response.body).to include('Confirm that you want to update 1 record.')
    original_token = preview_token

    original.update!(last_name: 'Jones')
    replacement.update!(last_name: 'Smith')
    patch path, params: { bulk_update: changes.merge(confirm: '1', preview_token: original_token) }

    expect(response).to have_http_status(422)
    expect(original.reload.family_id).to eq('1')
    expect(replacement.reload.family_id).to eq('1')
    expect(bulk_update.records).to be_empty
    expect(response.body).to include('Review the updated preview before confirming.')
    expect(response.body).to include('Confirm that you want to update 1 record.')
    expect(preview_token).not_to eq(original_token)

    patch path, params: { bulk_update: changes.merge(confirm: '1', preview_token: preview_token) }
    expect(response).to redirect_to(path)
    expect(original.reload.family_id).to eq('1')
    expect(replacement.reload.family_id).to eq('2')
    expect(bulk_update.records.reload.map(&:record)).to eq([replacement])
  end

  it 'requires a new preview when the replacement value changes during confirmation' do
    matching = create(:census1920_record)
    path = census_bulk_path(year: 1920, id: bulk_update.id)

    patch path, params: { bulk_update: changes }
    patch path, params: { bulk_update: changes.merge(value_to: '3', confirm: '1', preview_token: preview_token) }

    expect(response).to have_http_status(422)
    expect(matching.reload.family_id).to eq('1')
    expect(bulk_update.records).to be_empty

    patch path, params: { bulk_update: changes.merge(value_to: '3', confirm: '1', preview_token: preview_token) }
    expect(response).to redirect_to(path)
    expect(matching.reload.family_id).to eq('3')
  end

  it 'provides no confirmation for a search with zero matches' do
    bulk_update.update!(search_criteria: { s: { last_name_eq: 'Smith' }, locality_id: nil })
    other = create(:census1920_record, last_name: 'Jones', reviewed_at: Time.current)
    path = census_bulk_path(year: 1920, id: bulk_update.id)

    patch path, params: { bulk_update: changes }
    expect(response).to have_http_status(422)
    expect(response.body).to include('until your criteria finds matching records')
    expect(Nokogiri::HTML(response.body).at_css('input[name="bulk_update[confirm]"]')).to be_nil

    patch path, params: { bulk_update: changes.merge(confirm: '1') }
    expect(response).to have_http_status(422)
    expect(other.reload.family_id).to eq('1')
    expect(bulk_update.records).to be_empty
  end

  it 'rejects viewing, editing, applying, and deleting a bulk update through another census year' do
    record = create(:census1920_record)
    path = census_bulk_path(year: 1910, id: bulk_update.id)

    expect { get path }.to raise_error(ActiveRecord::RecordNotFound)
    expect { get edit_census_bulk_path(year: 1910, id: bulk_update.id) }
      .to raise_error(ActiveRecord::RecordNotFound)
    expect { patch path, params: { bulk_update: changes.merge(confirm: '1') } }
      .to raise_error(ActiveRecord::RecordNotFound)
    expect { delete path }.to raise_error(ActiveRecord::RecordNotFound)

    expect(record.reload.family_id.to_s).to eq('1')
    expect(bulk_update.reload.value_to).to be_nil
    expect(bulk_update.records).to be_empty
  end

  def preview_token
    input = Nokogiri::HTML(response.body).at_css('input[type="hidden"][name="bulk_update[preview_token]"]')
    expect(input&.[]('value')).to be_present
    input['value']
  end
end
