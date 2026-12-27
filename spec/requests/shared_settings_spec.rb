# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe 'Shared settings for Census requests', type: :request do
  include Devise::Test::IntegrationHelpers
  include_context 'CSV download verification'

  self.use_transactional_tests = false

  let(:csv_paths) { ['/census/us/1910/search.csv?s%5Benum_dist_eq%5D=171', '/census/1910.csv'] }

  around do |example|
    Dir.mktmpdir('hf-shared-settings') do |directory|
      @cache_directory = Pathname.new(directory)
      example.run
    end
  end

  before do
    allow(SiteLookupCache).to receive(:directory).and_return(@cache_directory)
  end

  it 'serves warm canonical and legacy verification GETs without querying settings' do
    user = create(:active_user)
    sign_in user
    csv_paths.each { |path| get path }
    expect(File.stat(@cache_directory.join('restricted')).mode & 0o777).to eq(0o700)

    queries = []
    subscriber = lambda do |*args|
      sql = args.last.fetch(:sql)
      queries << sql if sql.include?('FROM "settings"')
    end
    ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record') do
      csv_paths.each do |path|
        get path
        follow_redirect! if response.redirect?
        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq('text/html')
        expect(response.body).to include('csv_recaptcha_token')
      end
    end

    expect(queries).to be_empty
  ensure
    user&.destroy!
  end

  it 'uses the database when the settings cache directory is accessible to other users' do
    user = create(:active_user)
    sign_in user
    get csv_paths.first
    restricted = @cache_directory.join('restricted')
    File.chmod(0o755, restricted)

    expect(Setting).to receive(:load_values).and_call_original
    get csv_paths.first

    expect(response).to have_http_status(:ok)
  ensure
    File.chmod(0o700, restricted) if restricted&.exist?
    user&.destroy!
  end

  it 'denies the next anonymous Census request after public access is disabled' do
    setting = Setting.find_by!(key: 'enabled_public_1910')
    original_value = setting.value
    path = census_search_path(year: 1910, results: '1')
    get path
    expect(response).to have_http_status(:ok)

    setting.update!(value: '0')

    get path
    expect(response).to redirect_to(root_path)
  ensure
    setting&.update!(value: original_value)
  end
end
