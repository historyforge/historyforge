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

  it 'disallows contribution forms, navigation, CSV and filtered Census URLs while leaving bare landings and records crawlable' do
    get '/robots.txt'

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('text/plain')
    directives = response.body.scan(/^(Allow|Disallow):[ \t]+([^\s]+)/)

    rules = directives.map do |directive, pattern|
      # Robots patterns are prefixes unless they end in $, and * may span a
      # slash or the query delimiter. Match the full path and query below.
      prefix = Regexp.escape(pattern.delete_suffix('$')).gsub('\\*', '.*')
      ending = pattern.end_with?('$') ? '\z' : ''
      [/\A#{prefix}#{ending}/, pattern.bytesize, directive]
    end
    # The most specific matching rule wins. Allow wins a tie.
    allowed = lambda do |path|
      matches = rules.select { |regexp, _, _| regexp.match?(path) }
      winner = matches.max_by { |_, length, directive| [length, directive == 'Allow' ? 1 : 0] }
      winner.nil? || winner.last == 'Allow'
    end
    blocked = [
      '/search', '/search?q=Smith', '/search/?q=Smith', '/search.html?q=Smith',
      '/forge', '/locality/forge', '/people.csv?f%5B%5D=name', '/people/download.csv',
      '/buildings.csv', '/buildings/download.csv', '/localities/census_coverage_template',
      '/vocabularies/12/terms.csv', '/vocabularies/12/terms/download.csv',
    ]
    expect(census_records_path(jurisdiction: 'us', year: 1880)).to eq('/census/us/1880')
    # Include a future year and a non-federal jurisdiction outside the current registry.
    legacy_landings = CensusYears::YEARS.map { |year| "/census/#{year}" } + ['/census/2060']
    canonical_landings = CensusRegistry.all.map { |definition| "/census/#{definition.jurisdiction}/#{definition.year}" }
    canonical_landings.concat(%w[/census/us/2060 /census/us-ny/1925])
    blocked.concat(%w[/census/search/1880?s%5Bage_eq%5D=30 /census/summary/1880.csv?facet=age])
    legacy_landings.each { |landing| blocked << "#{landing}/summary" }
    canonical_landings.each do |landing|
      blocked.concat(["#{landing}/search", "#{landing}/summary", "#{landing}/search?results=1", "#{landing}/summary.csv?facet=age"])
    end

    landings = legacy_landings + canonical_landings
    crawlable = landings.flat_map { |landing| [landing, "#{landing}/", "#{landing}.html"] }
    landings.each do |landing|
      blocked.concat(["#{landing}?s%5Bage_eq%5D=30", "#{landing}/?locality_slug=ithaca",
                      "#{landing}.html?results=1", "#{landing}.html/?results=1", "#{landing}.csv?f%5B%5D=name"])
    end

    filters = %w[s%5Bage_eq%5D=30 s=Smith results=1 sort%5B0%5D=age scope=unhoused
                 summary_rows%5Bsex%5D=value locality_slug=ithaca facet=race f%5B%5D=age g%5Bname%5D=test]
    filters.each do |filter|
      blocked.concat(["/census/us/1880?#{filter}", "/census/us/1880?locale=en&#{filter}"])
    end

    records = ['/people/123', '/buildings/123'] + landings.map { |landing| "#{landing}/123" }
    records.each do |record|
      crawlable.concat([record, "#{record}?navigation=previous", "#{record}?ref=/summary", "#{record}.html?ref=/summary"])
      crawlable << "#{record}?navigation%5Bresults%5D=1&navigation%5Bs%5D%5Bage_eq%5D=30"
      %w[next previous return_to_search].each do |action|
        endpoint = "#{record}/#{action}"
        blocked.concat([endpoint, "#{endpoint}?navigation%5Bresults%5D=1", "#{endpoint}/"])
      end
    end
    canonical_landings.each do |landing|
      crawlable.concat(["#{landing}/123-daisy-drake?ref=/summary", "#{landing}/1910?navigation=next"])
    end

    ['', '/people/123', '/buildings/123'].product(%w[photographs videos audios narratives]).each do |parent, media|
      index = "#{parent}/#{media}"
      blocked.concat(["#{index}/new", "#{index}/new?source=record", "#{index}/new/"])
      crawlable.concat([index, "#{index}/456"])
    end

    aggregate_failures 'robots.txt URL matching' do
      blocked.each do |path|
        expect(allowed.call(path)).to be(false), "Expected robots.txt to disallow #{path}"
      end
      crawlable.each do |path|
        expect(allowed.call(path)).to be(true), "Expected robots.txt to allow #{path}"
      end
    end
  end
end
