# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Preferred Person names and variants', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:person) { create(:person, first_name: 'Blanche', middle_name: 'I', last_name: 'Stillwell', sex: 'F') }

  it 'publishes distinct first and last name variants alongside full census observations' do
    census_fields = { person:, first_name: 'Blanche', sex: 'F', reviewed_at: Time.current }
    create(:census1910_record, **census_fields, middle_name: nil, last_name: 'Stillwell')
    create(:census1920_record, **census_fields, name_prefix: 'Mrs', middle_name: 'Isabel', last_name: 'Turk')
    person.names.create!(first_name: 'Blanche', last_name: 'Stillwell')
    person.names.create!(first_name: 'Blanche', middle_name: 'I', last_name: 'Turk')

    get api_v1_person_path(person)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('name' => 'Blanche I Stillwell', 'alternate_names' => ['Blanche Turk'])
    expect(response.parsed_body.fetch('census_observations').pluck('name')).to eq(['Blanche Stillwell', 'Mrs Blanche Isabel Turk'])

    get person_path(person)
    expect(response).to have_http_status(:ok)
    page = response.parsed_body
    expect(page.at_css('h1').text).to eq('Blanche I Stillwell')
    alternate_row = page.css('table[aria-label="Person details"] tr').find { |row| row.at_css('th').text == 'Also recorded as' }
    expect(alternate_row.at_css('td').text).to eq('Blanche Turk')
    expect(JSON.parse(page.at_css('script[type="application/ld+json"]').text)).to include('alternateName' => ['Blanche Turk'])
    expect(page.css('#person-census-table td a').map(&:text)).to include('Stillwell, Blanche', 'Turk, Blanche Isabel Mrs')
  end

  it 'labels first and last names and saves an edited variant through the rendered form' do
    sign_in person_editor
    variant = person.names.create!(first_name: 'Blanche', last_name: 'Turk')
    get edit_person_path(person)
    expect(response).to have_http_status(:ok)
    form = response.parsed_body.at_css("form[action='#{person_path(person)}']")
    identifier = form.at_css("input[name$='[id]'][value='#{variant.id}']")
    prefix = identifier['name'].delete_suffix('[id]')
    existing = { first_name: 'Blanche', last_name: 'Turk' }
    revised = { first_name: 'Blanca', last_name: 'Turke' }
    inputs = { identifier['name'] => identifier['value'], '_method' => form.at_css('input[name="_method"]')['value'] }

    existing.each do |field, value|
      input = form.at_css("input[name='#{prefix}[#{field}]']")
      expect(input['value']).to eq(value)
      expect(form.at_css("label[for='#{input['id']}']").text).to eq("Variant #{field.to_s.humanize.titleize}")
      inputs[input['name']] = revised.fetch(field)
    end
    { name_prefix: 'Mrs', middle_name: 'Isabel', name_suffix: 'Jr' }.each do |field, value|
      expect(form.at_css("input[name='#{prefix}[#{field}]']")).to be_nil
      inputs["#{prefix}[#{field}]"] = value
    end

    post form['action'], params: Rack::Utils.parse_nested_query(inputs.to_query)
    expect(response).to redirect_to(person_path(person))
    expect(variant.reload).to have_attributes(
      **revised, name_prefix: nil, middle_name: nil, name_suffix: nil, searchable_name: 'Blanca Turke'
    )
    expect(person.reload.name).to eq('Blanche I Stillwell')
    expect(Person.fuzzy_name_search(['Blanca Turke'])).to include(person)
  end

  it 'retains a variant edit for correction when it duplicates another variant' do
    sign_in person_editor
    edited = person.names.create!(first_name: 'Blanche', last_name: 'Turk')
    person.names.create!(first_name: 'Blanche', last_name: 'Stillman')
    original_locality = create(:locality)
    replacement_locality = create(:locality)
    person.localities << original_locality
    patch person_path(person), params: {
      person: {
        locality_ids: [replacement_locality.id],
        names_attributes: { '0' => { id: edited.id, first_name: 'Blanche', last_name: 'Stillman' } }
      }
    }

    expect(response).to have_http_status(:unprocessable_content)
    page = response.parsed_body
    expect(page.at_css('[role="alert"]').text).to include('same first and last name')
    identifier = page.at_css("input[name$='[id]'][value='#{edited.id}']")
    prefix = identifier['name'].delete_suffix('[id]')
    expect(page.at_css("input[name='#{prefix}[last_name]']")['value']).to eq('Stillman')
    expect(edited.reload.last_name).to eq('Turk')
    expect(person.reload.locality_ids).to eq([original_locality.id])
  end

  it 'rejects a stale variant edit after the name has become preferred' do
    sign_in person_editor
    variant = person.names.create!(first_name: 'Blanche', last_name: 'Turk')
    get edit_person_path(person)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css("input[name$='[id]'][value='#{variant.id}']")).to be_present

    patch person_path(person), params: { person: { last_name: 'Turk' } }
    expect(response).to redirect_to(person_path(person))
    expect(variant.reload.searchable_name).to eq('Blanche I Turk')
    indexed_names = person.reload.names.pluck(:id, :searchable_name)

    stale_variant = { id: variant.id, first_name: 'Blanche', last_name: 'Turke' }
    [{ '0' => stale_variant }, [stale_variant], stale_variant].each do |names_attributes|
      patch person_path(person), params: {
        person: { first_name: 'Blanche', middle_name: 'I', last_name: 'Stillwell', names_attributes: }
      }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body.text).to include('This name is no longer an editable variant.')
      expect(person.reload.name).to eq('Blanche I Turk')
      expect(person.names.pluck(:id, :searchable_name)).to eq(indexed_names)
    end
  end

  it 'indexes an editorial update to all five preferred fields' do
    sign_in person_editor
    revised = { name_prefix: 'Dr', first_name: 'Blanca', middle_name: 'Isabel', last_name: 'Turke', name_suffix: 'Jr' }

    patch person_path(person), params: { person: revised }

    expect(response).to redirect_to(person_path(person))
    expect(person.reload).to have_attributes(**revised, name: 'Dr Blanca Isabel Turke Jr')
    index_name = 'Dr Blanca Isabel Turke Jr'
    expect(person.names.find_by!(searchable_name: index_name)).to have_attributes(**revised)
    expect(person.variant_names.map(&:short_name)).to include('Blanche Stillwell')
    expect(Person.fuzzy_name_search([index_name])).to include(person)
  end

  it 'preserves a deliberately omitted preferred middle name when a census record includes one' do
    sign_in person_editor
    preferred = person.names.where(is_primary: true).sole
    patch person_path(person), params: { person: { middle_name: '' } }
    expect(response).to redirect_to(person_path(person))

    create(:census1910_record, person:, first_name: 'Blanche', middle_name: 'I', last_name: 'Stillwell',
                               sex: 'F', reviewed_at: Time.current)

    get api_v1_person_path(person)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('name' => 'Blanche Stillwell', 'alternate_names' => [])
    expect(response.parsed_body.fetch('census_observations').pluck('name')).to eq(['Blanche I Stillwell'])
    expect(person.reload.names.where(is_primary: true).sole).to eq(preferred)
    expect(preferred.reload.searchable_name).to eq('Blanche Stillwell')
  end

  it 'indexes the preferred name when its existing variant is removed in the same edit' do
    sign_in person_editor
    variant = person.names.create!(first_name: 'Blanche', last_name: 'Turk')

    patch person_path(person), params: {
      person: { last_name: 'Turk', names_attributes: { '0' => { id: variant.id, _destroy: '1' } } }
    }

    expect(response).to redirect_to(person_path(person))
    expect(PersonName.exists?(variant.id)).to be(false)
    expect(person.reload.names.find_by!(searchable_name: 'Blanche I Turk')).to have_attributes(first_name: 'Blanche', last_name: 'Turk')
  end

  def person_editor
    create(:active_user).tap { |user| user.add_role(Role.find_by(name: 'person record editor')) }
  end
end
