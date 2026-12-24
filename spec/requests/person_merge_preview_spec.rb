# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Person merging', type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings

  let(:source) { create(:person) }
  let(:target) { create(:person) }
  let(:preview_path) { new_person_merge_path(target, merge_id: source.id) }

  it 'shows linked census records on both sides even when their detail pages are restricted' do
    editor = create(:active_user)
    editor.add_role Role.find_by(name: 'person record editor')
    sign_in editor

    unreviewed = create(:census1910_record, person: source)
    restricted = create(:census1930_record, person: target, reviewed_at: Time.current)
    set_census_publication(1910, public: true)
    set_census_publication(1930, public: false, private: false)

    get preview_path

    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.css('.card-body tbody a').map { |link| link['href'] })
      .to eq([polymorphic_path(unreviewed), polymorphic_path(restricted)])
    form = page.at_css("form[action$='#{person_merges_path(target)}']")
    expect(form['method']).to eq('post')
    source_id = form.at_css('input[type="hidden"][name="merge_id"]')['value']
    expect(source_id).to eq(source.id.to_s)

    [unreviewed, restricted].each do |record|
      get polymorphic_path(record)
      expect(response).to redirect_to(root_path)
    end

    post form['action'], params: { merge_id: source_id }
    expect(response).to redirect_to(person_path(target))
    expect(Person.exists?(source.id)).to be(false)
    expect(unreviewed.reload.person_id).to eq(target.id)
    expect(restricted.reload.person_id).to eq(target.id)
  end

  it 'denies the preview to signed-in readers without merge permission' do
    sign_in create(:active_user)

    get preview_path

    expect(response).to redirect_to(root_path)
  end

  [1940, 1950].each do |year|
    it "cites spouses on consecutive #{year} sheets in both biographies after a merge" do
      factory = :"census#{year}_record"
      locality = create(:locality)
      john = create(:person, first_name: 'John', last_name: 'Mann', sex: 'M')
      jack = create(:person, first_name: 'Jack', last_name: 'Mann', sex: 'M')
      sarah = create(:person, first_name: 'Sarah', last_name: 'Mann', sex: 'F')
      household = { locality:, enum_dist: '52', family_id: '119', street_name: 'East Lansing', street_suffix: 'Rd' }
      head = create(factory, **household, person: jack, first_name: 'Jack', last_name: 'Mann', sex: 'M',
                      page_number: 12, line_number: 30, relation_to_head: 'Head')
      wife = create(factory, **household, person: sarah, first_name: 'Sarah', last_name: 'Mann', sex: 'F',
                      page_number: 13, line_number: 1, relation_to_head: 'Wife')
      create(factory, **household.merge(enum_dist: '53'), first_name: 'Walter', last_name: 'Jones',
               page_number: 13, line_number: 1, relation_to_head: 'Head')
      create(:census1930_record, person: john)
      set_census_publication(year, private: true)
      sign_in create(:administrator)

      post person_merges_path(john), params: { merge_id: jack.id }
      expect(response).to redirect_to(person_path(john))
      follow_redirect!

      biography = Nokogiri::HTML(response.body).at_css('.person-biography')
      expect(biography.text).to include('His wife was Sarah Mann.')
      expect(biography.css('a').map { |link| link['href'] }).to include(polymorphic_url(wife, **People::PublicUrlOptions.call))

      get person_path(sarah)
      biography = Nokogiri::HTML(response.body).at_css('.person-biography')
      expect(biography.text).to include('Her husband was John Mann.')
      expect(biography.css('a').map { |link| link['href'] }).to include(polymorphic_url(head, **People::PublicUrlOptions.call))
    end
  end
end
