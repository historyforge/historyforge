# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census household matching', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:reviewer) do
    create(:active_user).tap do |user|
      user.add_role Role.find_by(name: 'reviewer')
      user.add_role Role.find_by(name: 'editor')
    end
  end
  let(:locality) { create(:locality) }
  let(:anchor) { create(:person, first_name: 'Robert', last_name: 'Chen') }
  let(:candidate) { create(:person, first_name: 'Elizabeth', last_name: 'Morales', sex: 'F') }
  let(:household_section) { Nokogiri::HTML(response.body).at_css('section[aria-label="Household-supported suggestions"]') }

  before do
    allow(Setting).to receive(:can_view_public?).and_call_original
    allow(Setting).to receive(:can_view_public?).with(1910).and_return(true)
    allow(Setting).to receive(:can_view_public?).with(1920).and_return(true)

    source_anchor = create(:census1910_record, locality:, person: anchor, first_name: 'Robert',
                           middle_name: nil, last_name: 'Chen')
    @later_anchor = create(:census1920_record, locality:, person: anchor,
                           first_name: 'Robert', middle_name: nil, last_name: 'Chen')
    @appearance = create(:census1920_record, locality:, person: candidate, first_name: 'Elizabeth',
                         middle_name: nil, last_name: 'Morales', sex: 'F', age: 34, relation_to_head: 'Daughter')
    @record = create(:census1910_record, locality:, first_name: 'Elizabeth', middle_name: nil, last_name: 'Chen',
                     sex: 'F', age: 24, relation_to_head: 'Daughter')
    [source_anchor, @later_anchor, @appearance, @record].each do |row|
      row.update_column(:reviewed_at, Time.current)
    end
    sign_in reviewer
  end

  it 'shows a household-only match and saves it through the confirmed match form' do
    existing_record = create(:census1910_record, locality:, person: candidate, family_id: 2, dwelling_number: 2,
                             first_name: 'Elizabeth', middle_name: nil, last_name: 'Morales', sex: 'F', age: 24)

    get polymorphic_path(@record)

    expect(response).to have_http_status(:ok)
    expect(household_section).to be_present
    links = household_section.css('a').to_h { |link| [link['href'], link.text.squish] }
    expect(links).to include(
      person_path(candidate) => candidate.name,
      person_path(anchor) => anchor.name,
      polymorphic_path(@later_anchor) => '1920 census',
      polymorphic_path(@appearance) => @appearance.name
    )
    expect(household_section.text).to include('Shares 1 linked household member')

    form = household_section.at_css("form[action='#{polymorphic_path(@record)}']")
    expect(form).to be_present
    expect(form.at_css('input[name="_method"]')['value']).to eq('patch')
    expect(form.at_css('input[type="submit"]')['value']).to eq('Match!')
    expect(form['data-turbo-confirm']).to include(@record.decorate.name, candidate.name)
    person_id = form.at_css('input[type="hidden"][name="census_record[person_id]"]')['value']
    expect(person_id).to eq(candidate.id.to_s)
    expect(@record.reload.person_id).to be_nil

    patch form['action'], params: { census_record: { person_id: } }

    expect(response).to redirect_to(polymorphic_path(@record))
    expect(@record.reload.person).to eq(candidate)
    expect(existing_record.reload.person).to eq(candidate)
  end

  it 'omits the suggestion when its census evidence is in an unavailable year' do
    allow(Setting).to receive(:can_view_public?).with(1920).and_return(false)
    allow(Setting).to receive(:can_view_private?).and_call_original
    allow(Setting).to receive(:can_view_private?).with(1920).and_return(false)

    get polymorphic_path(@record)

    expect(response).to have_http_status(:ok)
    expect(household_section).to be_nil
    expect(response.body).not_to include(polymorphic_path(@later_anchor), polymorphic_path(@appearance))
  end
end
