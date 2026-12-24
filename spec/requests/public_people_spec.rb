# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Public Person pages', type: :request do
  include Devise::Test::IntegrationHelpers

  it 'serves the title, canonical URL, summary and source links to an anonymous crawler' do
    previous = ENV['BASE_URL']
    ENV['BASE_URL'] = 'https://history.example'
    person = create(:person)
    record = create(:census1910_record, person:, reviewed_at: Time.current, age: 30,
                                       street_name: 'Coddington', street_suffix: 'Rd')
    host! 'request.example'
    https!

    get person_path(person, ref: 'search'), headers: { 'User-Agent' => 'Googlebot' }

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/html')
    expect(response.headers['X-Robots-Tag']).to be_nil

    html = Nokogiri::HTML(response.body)
    head = html.at_css('head')
    expect(head.at_css('title').text).to eq("#{person.name} | HistoryForge")
    expect(head.css('meta[name="robots"]')).to be_empty
    expect(head.css('link[rel="canonical"]').map { |tag| tag['href'] }).to eq([
      person_url(person, host: 'history.example', protocol: 'https'),
    ])
    summary = html.at_css('section[aria-label="Biography"]')
    expect(html.at_css('body h1').text).to eq(person.name)
    expect(summary.at_css('p').text).to include('lived on Coddington Rd')
    expect(head.css('meta[name="description"]').map { |tag| tag['content'] }).to eq([summary.at_css('p').text])
    source_url = summary.at_css('a')['href']
    expect(source_url).to eq(polymorphic_url(record, host: 'history.example', protocol: 'https'))

    get source_url, headers: { 'User-Agent' => 'Googlebot' }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css('h1').text).to include(record.first_name, record.last_name)
  ensure
    ENV['BASE_URL'] = previous
  end

  it 'returns 406 when a crawler requests only Markdown' do
    get person_path(create(:person)), headers: { 'Accept' => 'text/markdown', 'User-Agent' => 'MarkdownWorker 1.0' }

    expect(response).to have_http_status(:not_acceptable)
    expect(response.body).to be_empty
  end

  it 'keeps signed-in census evidence out of search metadata' do
    person = create(:person)
    create(:census1910_record, person:, occupation: 'Carpenter')
    sign_in create(:administrator)

    get person_path(person)

    expect(response).to have_http_status(:ok)
    html = Nokogiri::HTML(response.body)
    expect(html.at_css('section[aria-label="Biography"]').text).to include('Carpenter')
    expect(html.at_css('head meta[name="description"]')).to be_nil
  end

  it 'escapes the public description in the metadata attribute' do
    person = create(:person, description: '<p>A <em>local</em> historian "of note".</p>')

    get person_path(person)

    html = Nokogiri::HTML(response.body)
    expect(html.at_css('head meta[name="description"]')['content']).to eq('A local historian "of note".')
  end

  it 'omits the meta description when the public representation has none' do
    get person_path(create(:person))

    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).css('head meta[name="description"]')).to be_empty
  end

  it 'uses a single Person description when a CMS layout also defines one' do
    person = create(:person, description: 'A public history profile.')
    Cms::Page.create!(controller: 'People::MainController', action: 'show',
                     title: 'Profile layout', description: 'Generic profile description')

    get person_path(person)

    expect(response).to have_http_status(:ok)
    head = Nokogiri::HTML(response.body).at_css('head')
    expect(head.css('meta[name="description"]').map { |tag| tag['content'] }).to eq([person.description])
    expect(head.css('link[rel="canonical"]').size).to eq(1)
  end

  it 'disallows Forge, filtered census searches, and summaries while allowing individual records' do
    get '/robots.txt'

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/plain')
    disallows = response.body.scan(/^Disallow:[ \t]+([^\s]+)/).flatten

    rules = disallows.map do |pattern|
      /\A#{Regexp.escape(pattern).gsub('\\*', '.*')}/
    end
    blocked = ['/forge', '/locality/forge']
    crawlable = ['/people/123?ref=search', '/buildings/123']
    CensusYears::YEARS.each do |year|
      legacy = "/census/#{year}"
      canonical = "/census/us/#{year}"
      blocked.concat(["/census/search/#{year}?s%5Bage_eq%5D=30", "/census/summary/#{year}.csv?facet=age",
                      "#{legacy}/summary", "#{canonical}/search?results=1", "#{canonical}/summary.csv?facet=age"])
      [legacy, canonical].each do |landing|
        crawlable.concat([landing, "#{landing}/123", "#{landing}/123?navigation=previous", "#{landing}/123?ref=/summary"])
      end
    end

    aggregate_failures 'robots.txt URL matching' do
      blocked.each do |path|
        expect(rules.any? { |rule| rule.match?(path.split('?').first) }).to be(true), "Expected robots.txt to disallow #{path}"
      end
      crawlable.each do |path|
        expect(rules.none? { |rule| rule.match?(path.split('?').first) }).to be(true), "Expected robots.txt to allow #{path}"
      end
    end
  end
end
