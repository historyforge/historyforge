# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building merge preview', type: :request do
  include Devise::Test::IntegrationHelpers
  include CensusPublicationSettings

  let(:locality) { create(:locality) }
  let(:source) { create(:building, locality:) }
  let(:target) { create(:building, locality:) }
  let(:preview_path) { new_building_merge_path(target, merge_id: source.id) }

  def preview_rows(page, heading)
    columns = page.css('.row > .col-6')
    columns.find { |column| column.at_css('h3')&.text == heading }
  end

  it 'previews and transfers directly linked draft and disabled rows without including inherited residents' do
    set_census_publication(1910, public: true, private: false)
    set_census_publication(1930, public: false, private: false)
    predecessor = create(:building, :reviewed, locality:)
    source.update!(parent: predecessor, hive_year: 1920)
    source.split_link(predecessor)
    source_row = create(:census1910_record, locality:, building: source)
    target_row = create(:census1930_record, locality:, building: target, person: create(:person),
                                           reviewed_at: Time.current)
    inherited_row = create(:census1910_record, locality:, building: predecessor, person: create(:person),
                                              reviewed_at: Time.current)
    sign_in create(:builder)

    get preview_path

    expect(response).to have_http_status(:ok)
    page = response.parsed_body
    expect(preview_rows(page, 'Merge Source').css('tbody a').map { |link| link['href'] })
      .to eq([polymorphic_path(source_row)])
    expect(preview_rows(page, 'Merge Target').css('tbody a').map { |link| link['href'] })
      .to eq([polymorphic_path(target_row)])
    expect(page.at_css("a[href='#{polymorphic_path(inherited_row)}']")).to be_nil
    form = page.at_css("form[action$='#{building_merges_path(target)}']")
    expect(form['method']).to eq('post')
    source_id = form.at_css('input[type="hidden"][name="merge_id"]')['value']
    expect(source_id).to eq(source.id.to_s)

    [source_row, target_row].each do |row|
      get polymorphic_path(row)
      expect(response).to redirect_to(root_path)
    end

    post form['action'], params: { merge_id: source_id }
    expect(response).to redirect_to(building_path(target))
    expect(Building.exists?(source.id)).to be(false)
    expect(source_row.reload.building_id).to eq(target.id)
    expect(target_row.reload.building_id).to eq(target.id)
    expect(inherited_row.reload.building_id).to eq(predecessor.id)
  end

  it 'renders census schedules without marital status or household relationships on both sides' do
    set_census_publication(1850, public: true)
    source.update!(reviewed_at: Time.current)
    target.update!(reviewed_at: Time.current)
    source_row, target_row = [source, target].each_with_index.map do |building, index|
      create(:census1850_record, locality:, building:, person: create(:person), reviewed_at: Time.current,
                                 first_name: 'Ada', last_name: "Resident#{index}", family_id: '1',
                                 page_number: 1, line_number: index + 1)
    end
    sign_in create(:builder)

    get preview_path

    expect(response).to have_http_status(:ok)
    page = response.parsed_body
    { 'Merge Source' => source_row, 'Merge Target' => target_row }.each do |heading, record|
      column = preview_rows(page, heading)
      expect(column.at_css("a[href='#{polymorphic_path(record)}']")).to be_present
      expect(column.text).to include(record.name)
      expect(column.text).not_to include('Marital Status', 'Relation to Head')
    end
  end

  it 'denies the preview to readers without building merge permission' do
    sign_in create(:active_user)

    get preview_path

    expect(response).to redirect_to(root_path)
  end
end
