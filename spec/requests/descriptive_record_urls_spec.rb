# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Descriptive record URLs', type: :request do
  include Devise::Test::IntegrationHelpers

  it 'resolves current and outdated person slugs with one numeric canonical URL' do
    person = create(:person, first_name: 'Мария', last_name: '工藤')
    numeric_path = person_path(person)
    outdated_path = person_path(DescriptiveRecordUrl.parameter(person.id, person.reload.name))
    expect(URI::DEFAULT_PARSER.unescape(outdated_path)).to include('мария', '工藤')

    person.update!(first_name: 'Mary', last_name: 'Jones')
    current_path = person_path(DescriptiveRecordUrl.parameter(person.id, person.reload.name))
    expect(current_path).not_to eq(outdated_path)

    [numeric_path, current_path, outdated_path].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect_canonical(numeric_path)
    end
  end

  it 'keeps old address slugs working after a building is renamed' do
    building = create(:building, :reviewed, name: nil,
                                 addresses: [build(:address, house_number: '92', name: 'Foundry', suffix: 'St')])
    numeric_path = building_path(building)
    old_path = building_path(DescriptiveRecordUrl.parameter(building.id, building.primary_street_address))
    expect(old_path).to include('-foundry-st')

    building.update!(name: 'Foundry House')
    new_path = building_path(DescriptiveRecordUrl.parameter(building.id, building.name))

    [numeric_path, old_path, new_path].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect_canonical(numeric_path)
    end
  end

  it 'applies building read permission on both URL variants' do
    building = create(:building)
    paths = [building_path(building), building_path("#{building.id}-unreviewed")]
    paths.each do |path|
      get path
      expect(response).to redirect_to(root_path)
    end

    sign_in create(:administrator)
    paths.each do |path|
      get path
      expect(response).to have_http_status(:ok)
    end
  end

  it 'rejects a malformed numeric prefix and falls back to a numeric URL for empty descriptions' do
    person = create(:person)
    expect { get person_path("#{person.id}x-old-name") }.to raise_error(ActiveRecord::RecordNotFound)
    expect(DescriptiveRecordUrl.parameter(person.id, '―')).to eq(person.id.to_s)
  end

  def expect_canonical(path)
    doc = Nokogiri::HTML(response.body)
    canonical = doc.at_css('link[rel="canonical"]')['href']
    expect(canonical).to end_with(path)
    metadata = JSON.parse(doc.at_css('script[type="application/ld+json"]').text)
    expect(metadata['url']).to eq(canonical)
  end
end
