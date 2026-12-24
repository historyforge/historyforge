# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census bulk updates', type: :request do
  include CensusPublicationSettings
  include CensusRegistryFixture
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

  it 'previews matches, then updates only matches with an audit version for the confirming user', :versioning do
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
    version = matching.versions.where(event: 'update').sole
    expect(version.whodunnit).to eq(user.id.to_s)
    expect(version.comment).to eq('Bulk Update of family_id from "1" to "2".')
    expect(version.changeset.fetch('family_id')).to eq(%w[1 2])
  end

  it 'preserves the completed update when an earlier preview submits Never Mind', :versioning do
    matching = create(:census1920_record)
    path = census_bulk_path(year: 1920, id: bulk_update.id)
    patch path, params: { bulk_update: changes }
    expect(response).to have_http_status(:unprocessable_content)
    cancel_path = preview_cancel_path
    token = preview_token

    patch path, params: { bulk_update: changes.merge(confirm: '1', preview_token: token) }
    expect(response).to redirect_to(path)
    audit_link = bulk_update.records.reload.sole
    version = matching.versions.where(event: 'update').sole

    delete cancel_path

    expect(BulkUpdate.exists?(bulk_update.id)).to be(true)
    expect(bulk_update.reload.records.reload).to eq([audit_link])
    expect(audit_link.record).to eq(matching)
    expect(matching.reload.family_id).to eq('2')
    expect(matching.versions.where(event: 'update').sole).to eq(version)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(path)
    follow_redirect!
    expect(response.parsed_body.at_css('#alerts').text).to include('completed bulk update cannot be canceled')
  end

  it 'cancels an unconfirmed draft through its preview link' do
    matching = create(:census1920_record)
    id = bulk_update.id
    patch census_bulk_path(year: 1920, id:), params: { bulk_update: changes }
    expect(response).to have_http_status(:unprocessable_content)

    delete preview_cancel_path

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(census_bulk_index_path(year: 1920))
    expect(BulkUpdate.exists?(id)).to be(false)
    expect(matching.reload.family_id).to eq('1')
  end

  it 'denies viewing or modifying bulk updates after the selected schedule is disabled' do
    set_census_publication(1920, public: true, private: true)
    matching = create(:census1920_record)
    path = census_bulk_path(year: 1920, id: bulk_update.id)
    patch path, params: { bulk_update: changes }
    expect(response).to have_http_status(:unprocessable_content)
    token = preview_token
    cancel_path = preview_cancel_path
    set_census_publication(1920, public: false, private: false)

    [census_bulk_index_path(year: 1920), path, edit_census_bulk_path(year: 1920, id: bulk_update.id)].each do |url|
      get url
      expect(response).to redirect_to(root_path)
    end
    expect do
      post census_bulk_index_path(year: 1920), params: { bulk_update: { field: 'family_id' } }
    end.not_to change(BulkUpdate, :count)
    expect(response).to redirect_to(root_path)

    patch path, params: { bulk_update: changes.merge(confirm: '1', preview_token: token) }
    expect(response).to redirect_to(root_path)
    delete cancel_path
    expect(response).to redirect_to(root_path)
    expect(bulk_update.reload.records).to be_empty
    expect(matching.reload.family_id).to eq('1')
  end

  it 'shows a validation error when the confirmed replacement cannot be saved', :versioning do
    matching = create(:census1920_record, occupation: 'Clerk')
    update = BulkUpdate.create!(user:, year: 1920, field: 'occupation')
    path = census_bulk_path(year: 1920, id: update.id)
    replacement = { field: 'occupation', value_from: 'Clerk', value_to: '' }
    version_ids = matching.versions.ids

    patch path, params: { bulk_update: replacement }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include('Confirm that you want to update 1 record.')

    patch path, params: { bulk_update: replacement.merge(confirm: '1', preview_token: preview_token) }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.text).to include(
      "Could not update Census record ##{matching.id}", "Occupation can't be blank"
    )
    target_link = response.parsed_body.at_css("table a[href='#{polymorphic_path(matching)}']")
    expect(target_link.ancestors('tr').first.css('td').map(&:text)).to include('Clerk')
    expect(matching.reload.occupation).to eq('Clerk')
    expect(matching.versions.ids).to eq(version_ids)
    expect(update.records.reload).to be_empty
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

  context 'when two jurisdictions have a census in the same year' do
    let(:federal) { CensusRegistry.for_jurisdiction('us', 1920) }
    let!(:state) { register_state_census(year: 1920) }
    let(:criteria) { { 's' => { 'last_name_eq' => 'Smith' }, 'locality_id' => nil } }

    it 'previews and applies a scoped update using the state census model and form' do
      federal_row = create(:census1920_record, last_name: 'Smith', occupation: 'Clerk')
      state_row = create(:census1940_record, last_name: 'Smith', occupation: 'Clerk')
      excluded_row = create(:census1940_record, last_name: 'Jones', occupation: 'Clerk')
      search = BulkUpdate.search_verifier.generate([user.id, state.id, criteria])
      new_path = new_census_bulk_path(jurisdiction: state.jurisdiction, year: state.year, search:)

      get new_path

      expect(response).to have_http_status(:ok)
      field_options = Nokogiri::HTML(response.body).css('select[name="bulk_update[field]"] option')
      expect(field_options.map { |option| option['value'] }).to include('occupation_code')

      post census_bulk_index_path(jurisdiction: state.jurisdiction, year: state.year, search:),
           params: { bulk_update: { field: 'occupation' } }

      update = BulkUpdate.find_by!(user:, jurisdiction: state.jurisdiction, year: state.year, field: 'occupation')
      expect(update.search_criteria).to eq(criteria)
      expect(response).to redirect_to(edit_census_bulk_path(jurisdiction: state.jurisdiction, year: state.year, id: update.id))

      path = census_bulk_path(jurisdiction: state.jurisdiction, year: state.year, id: update.id)
      updates = { field: 'occupation', value_from: 'Clerk', value_to: 'Merchant' }
      patch path, params: { bulk_update: updates }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include('Confirm that you want to update 1 record.')

      patch path, params: { bulk_update: updates.merge(confirm: '1', preview_token: preview_token) }
      expect(response).to redirect_to(path)
      expect(update.records.reload.map(&:record)).to eq([state_row])
      expect(state_row.reload.occupation).to eq('Merchant')
      expect(federal_row.reload.occupation).to eq('Clerk')
      expect(excluded_row.reload.occupation).to eq('Clerk')

      follow_redirect!
      expect(response).to have_http_status(:ok)
      navigation = response.parsed_body.css('a').select { |link| ['Bulk Updates', 'Start Another'].include?(link.text) }
      paths = navigation.to_h { |link| [link.text, link['href']] }
      state_route = { jurisdiction: state.jurisdiction, year: state.year }
      expect(URI.parse(paths.fetch('Bulk Updates')).path).to eq(census_bulk_index_path(**state_route))
      expect(URI.parse(paths.fetch('Start Another')).path).to eq(new_census_bulk_path(**state_route))
      paths.each_value do |target|
        get target
        expect(response).to have_http_status(:ok)
      end
    end

    it 'rejects a federal bulk update ID on state routes' do
      path = census_bulk_path(jurisdiction: state.jurisdiction, year: state.year, id: bulk_update.id)

      expect { get path }.to raise_error(ActiveRecord::RecordNotFound)
      expect { get edit_census_bulk_path(jurisdiction: state.jurisdiction, year: state.year, id: bulk_update.id) }
        .to raise_error(ActiveRecord::RecordNotFound)
      expect { patch path, params: { bulk_update: changes.merge(confirm: '1') } }
        .to raise_error(ActiveRecord::RecordNotFound)
      expect { delete path }.to raise_error(ActiveRecord::RecordNotFound)

      expect(bulk_update.reload.value_to).to be_nil
    end

    it 'rejects search tokens from another jurisdiction, including historical federal tokens' do
      [[state, federal.id], [state, federal.year], [federal, state.id]].each do |destination, schedule|
        search = BulkUpdate.search_verifier.generate([user.id, schedule, criteria])

        get new_census_bulk_path(jurisdiction: destination.jurisdiction, year: destination.year, search:)

        expect(response).to have_http_status(:bad_request)
      end
    end
  end

  def preview_token
    input = Nokogiri::HTML(response.body).at_css('input[type="hidden"][name="bulk_update[preview_token]"]')
    expect(input&.[]('value')).to be_present
    input['value']
  end

  def preview_cancel_path
    link = response.parsed_body.at_css('form#edit_census_record a[data-turbo-method="delete"]')
    expect(link.text).to eq('Never Mind')
    link['href']
  end
end
