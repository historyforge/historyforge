# frozen_string_literal: true

namespace :buildings_detail_cache do
  desc 'Expire all cached Building details'
  task expire: :environment do
    abort 'Buildings detail cache expiration failed. See the application log.' unless Buildings::DetailPageCache.expire_all
  end
end
