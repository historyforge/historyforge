# frozen_string_literal: true

namespace :people_detail_cache do
  desc 'Expire all cached Person details and resume delivery after a storage failure'
  task expire: :environment do
    abort 'People detail cache expiration failed. See the application log.' unless People::DetailPageCache.expire_all(recover: true)
  end
end
