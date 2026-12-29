# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Building detail narratives', type: :request do
  include Devise::Test::IntegrationHelpers

  let(:building) { create(:building, :reviewed) }
  let(:author) { create(:active_user) }

  def story(label, weight:, people: [], published: true)
    create(:narrative, buildings: [building], created_by: author, reviewed_at: published ? Time.current : nil,
                       story: "Story #{label}", sources: "Source #{label}", weight:, people:)
  end

  def articles
    get building_path(building)
    expect(response).to have_http_status(:ok)
    response.parsed_body.css('article[id^="narrative_"]')
  end

  it 'loads eight stories, sources and empty person lists in three queries' do
    8.times { |n| story(n, weight: n) }
    queries = []
    capture = lambda do |event|
      sql = event.payload.fetch(:sql)
      next if event.payload[:cached]

      if sql.include?('action_text_rich_texts')
        queries << :text if event.payload[:binds].any? { |bind| %w[story sources].include?(bind.value_for_database) }
      elsif sql.include?('narratives_people')
        queries << :people
      end
    end

    ActiveSupport::Notifications.subscribed(capture, 'sql.active_record') do
      cards = articles
      expect(cards.size).to eq(8)
      cards.each_with_index do |card, n|
        expect(card.text).to include("Story #{n}", "Source #{n}")
        expect(card.css('a[href^="/people/"]')).to be_empty
      end
    end
    expect(queries.tally).to eq(text: 2, people: 1)
  end

  it 'keeps visible narratives in weight and ID order and sorts links within each narrative' do
    first, second = create_list(:person, 2, first_name: 'Mary', last_name: 'Smith')
    shared = create(:person, first_name: 'Zoe', last_name: 'Adams')
    private_person = create(:person)
    later = story('later', weight: 2, people: [shared])
    earlier = story('earlier', weight: 1, people: [second, shared, first])
    tied = story('tied', weight: 1)
    draft = story('draft', weight: 0, people: [private_person], published: false)

    cards = articles
    expect(cards.pluck('id')).to eq([earlier, tied, later].map { |row| "narrative_#{row.id}" })
    expect(cards.map { |card| card.css('a[href^="/people/"]').pluck('href') }).to eq([
      [person_path(shared), person_path(first), person_path(second)], [], [person_path(shared)]
    ])
    expect(response.body).not_to include('Story draft', 'Source draft')

    sign_in author
    own = articles.first
    expect(own['id']).to eq("narrative_#{draft.id}")
    expect(own.text).to include('Story draft', 'Source draft')
    expect(own.css('a[href^="/people/"]').pluck('href')).to eq([person_path(private_person)])
  end
end
