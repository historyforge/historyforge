# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe 'Cached detail layout assets', type: :request do
  around do |example|
    previous = ENV['HF_ACTION_CACHE']
    view = ActionView::Base
    manifest = view.assets_manifest
    resolvers = view.resolve_assets_with
    digest = view.digest_assets
    ENV['HF_ACTION_CACHE'] = '1'
    Dir.mktmpdir do |dir|
      @source = Pathname.new(dir).join('source').tap(&:mkpath)
      @assets = File.join(dir, 'assets')
      view.resolve_assets_with = %i[manifest environment]
      view.digest_assets = true
      example.run
    end
  ensure
    ENV['HF_ACTION_CACHE'] = previous
    view.assets_manifest = manifest
    view.resolve_assets_with = resolvers
    view.digest_assets = digest
  end

  def compile(name, content)
    @source.join(name).write(content)
    # Each image build starts with a fresh Sprockets environment.
    environment = Sprockets::Environment.new
    environment.append_path(@source.to_s)
    manifest = Sprockets::Manifest.new(environment, @assets)
    manifest.compile(name)
    ActionView::Base.assets_manifest = manifest
    manifest.assets.fetch(name)
  end

  def check_pages(status, asset)
    @paths.each do |url|
      get url
      expect(response).to have_http_status(:ok)
      expect(response.headers['X-HistoryForge-Detail-Cache']).to eq(status)
      expect(response.body).to include("/assets/#{asset}")
    end
  end

  it 'tracks the local assets included in the public head and header' do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    get person_path(create(:person))
    expect(response.headers['X-HistoryForge-Detail-Cache']).to eq('MISS')
    urls = response.parsed_body.css('head, #main-header').flat_map do |node|
      node.xpath('.//@src | .//@href | .//@content').map(&:value)
    end
    view = ActionView::Base.empty
    tracked = DetailPages::LayoutAssets::FILES.map { |name| view.asset_path(name) }
    expect(urls.grep(%r{\A/assets/}).uniq).to match_array(tracked)
  end

  it 'keeps warm documents across unrelated builds and refreshes all three layouts on JS or CSS changes' do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    record = create(:census1910_record, reviewed_at: Time.current)
    @paths = [census_record_path(year: 1910, id: record.id), person_path(create(:person)),
              building_path(create(:building, :reviewed, locality: record.locality))]

    js = compile('application.js', 'window.build = 1')
    compile('application.css', 'body { color: black }')
    check_pages('MISS', js)
    compile('unrelated.js', 'window.other = true')
    check_pages('HIT', js)

    next_js = compile('application.js', 'window.build = 200')
    expect(next_js).not_to eq(js)
    check_pages('MISS', next_js)
    check_pages('HIT', next_js)

    css = compile('application.css', 'body { color: green }')
    check_pages('MISS', css)
    check_pages('HIT', css)
  end
end
