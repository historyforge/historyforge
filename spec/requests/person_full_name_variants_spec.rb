# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Full Person name variants', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:person) { create(:person, first_name: 'Sophie', middle_name: 'June', last_name: 'Marsh', sex: 'F') }

  before do
    first = { person:, first_name: 'Sophie', last_name: 'Marsh', sex: 'F', reviewed_at: Time.current }
    create(:census1910_record, **first, middle_name: 'J')
    create(:census1920_record, **first, name_prefix: 'Dr', middle_name: 'June', name_suffix: 'Jr')
  end

  it 'publishes the distinct full names found in the Census' do
    get api_v1_person_path(person)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('name' => 'Sophie June Marsh')
    expect(response.parsed_body.fetch('alternate_names')).to contain_exactly('Sophie J Marsh', 'Dr Sophie June Marsh Jr')

    get person_path(person)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.text).to include('Sophie J Marsh', 'Dr Sophie June Marsh Jr')
  end

  it 'labels all five name fields and saves an edited variant through the rendered form' do
    sign_in person_editor
    variant = person.names.find_by!(name_suffix: 'Jr')
    get edit_person_path(person)
    expect(response).to have_http_status(:ok)
    form = response.parsed_body.at_css("form[action='#{person_path(person)}']")
    identifier = form.at_css("input[name$='[id]'][value='#{variant.id}']")
    prefix = identifier['name'].delete_suffix('[id]')
    existing = { name_prefix: 'Dr', first_name: 'Sophie', middle_name: 'June', last_name: 'Marsh', name_suffix: 'Jr' }
    revised = { name_prefix: 'Mrs', first_name: 'Sophia', middle_name: 'Joan', last_name: 'March', name_suffix: 'Sr' }
    inputs = { identifier['name'] => identifier['value'], '_method' => form.at_css('input[name="_method"]')['value'] }

    existing.each do |field, value|
      input = form.at_css("input[name='#{prefix}[#{field}]']")
      expect(input).to be_present
      expect(input['value']).to eq(value)
      expect(form.at_css("label[for='#{input['id']}']").text).to be_present
      inputs[input['name']] = revised.fetch(field)
    end

    post form['action'], params: Rack::Utils.parse_nested_query(inputs.to_query)
    expect(response).to redirect_to(person_path(person))
    expect(variant.reload).to have_attributes(**revised, searchable_name: 'Mrs Sophia Joan March Sr')
    expect(person.reload.name).to eq('Sophie June Marsh')
  end

  it 'indexes a new preferred middle name while preserving the existing primary flag' do
    sign_in person_editor
    previous = person.names.find_by!(is_primary: true)

    patch person_path(person), params: { person: { middle_name: 'Jane' } }

    expect(response).to redirect_to(person_path(person))
    expect(person.reload.name).to eq('Sophie Jane Marsh')
    expect(person.names.find_by!(searchable_name: 'Sophie Jane Marsh')).to have_attributes(middle_name: 'Jane')
    expect(person.names.where(is_primary: true).sole).to eq(previous)
  end

  it 'indexes the preferred name when its existing variant is removed in the same edit' do
    sign_in person_editor
    variant = person.names.find_by!(middle_name: 'J')

    patch person_path(person), params: {
      person: { middle_name: 'J', names_attributes: { '0' => { id: variant.id, _destroy: '1' } } }
    }

    expect(response).to redirect_to(person_path(person))
    expect(PersonName.exists?(variant.id)).to be(false)
    expect(person.reload.names.find_by!(searchable_name: 'Sophie J Marsh')).to have_attributes(middle_name: 'J')
  end

  def person_editor
    create(:active_user).tap { |user| user.add_role(Role.find_by(name: 'person record editor')) }
  end
end
