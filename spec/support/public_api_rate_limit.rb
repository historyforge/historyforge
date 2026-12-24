# frozen_string_literal: true

RSpec.shared_context 'public API rate limit' do
  include ActiveSupport::Testing::TimeHelpers

  around(:example, :public_api_rate_limit) do |example|
    @public_api_counter_keys = []
    observe = ->(event) { @public_api_counter_keys << event.payload.fetch(:key) }
    ActiveSupport::Notifications.subscribed(observe, 'cache_increment.active_support') { example.run }
  ensure
    @public_api_counter_keys.uniq.each { |key| PublicApiRateLimit::STORE.delete(key) }
  end

  def public_api_client(ip: '198.51.100.24')
    open_session.tap { |client| client.remote_addr = ip }
  end

  # Discover the key from a real request, then advance that same expiring counter.
  # The final allowed request and all blocked requests go through the controller.
  def exhaust_public_api_quota(client, first_path, last_path: first_path, last_method: :get)
    limit = PublicApiRateLimit::REQUESTS_PER_MINUTE
    skip 'public API rate limiting is disabled' unless limit.positive?

    client.get(first_path)
    expect(client.response).to have_http_status(:ok)
    key = @public_api_counter_keys.uniq.sole
    store = PublicApiRateLimit::STORE
    expect(store.read(key)).to eq(1)
    return if limit == 1

    store.increment(key, limit - 2)
    client.public_send(last_method, last_path)
    expect(client.response).to have_http_status(:ok)
    expect(store.read(key)).to eq(limit)
  end
end
