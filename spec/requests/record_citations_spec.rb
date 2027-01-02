# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Record citations', type: :request do
  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('APP_NAME').and_return('Tompkins HistoryForge')
    allow(ENV).to receive(:[]).with('BASE_URL').and_return('https://public.example.test')
  end

  it 'cites a person even without a biography or census links' do
    person = create(:person, first_name: 'Ada', last_name: 'March')
    get person_path(person, ref: 'search')

    expect_citations('person', 'Ada March', "https://public.example.test/people/#{person.id}")
  end

  it 'cites the building itself independently of search navigation' do
    building = create(:building, :reviewed, name: 'Lane & Sons')
    get building_path(building, ref: 'search')

    expect_citations('building', 'Lane & Sons', "https://public.example.test/buildings/#{building.id}")
  end

  def expect_citations(kind, title, url)
    expect(response).to have_http_status(:ok)
    panel = response.parsed_body.css('details.record-citations').sole
    expect(panel.at_css('summary').text).to eq("Cite this #{kind} record")
    expect(panel.css('a').map { |link| link['href'] }).to eq([url] * 4)
    expect(panel.css('[role="tab"]').map(&:text)).to eq(['Chicago', 'MLA 9', 'APA 7'])
    expect(panel.css('[data-target="clipboard.source"]').map { |node| node.text.squish }).to eq([
      "Tompkins HistoryForge. “#{title}.” Accessed [date accessed]. #{url}.",
      "“#{title}.” Tompkins HistoryForge, #{url}.",
      "#{title} [#{kind.capitalize} record]. (n.d.). Tompkins HistoryForge. #{url}"
    ])
    expect(panel.css('[data-action="clipboard#copyCitation"]').size).to eq(3)
  end
end
