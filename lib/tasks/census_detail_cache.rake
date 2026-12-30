# frozen_string_literal: true

namespace :census_detail_cache do
  desc 'Expire canonical Census detail documents (optionally set YEAR, or YEAR and JURISDICTION)'
  task expire: :environment do
    year = ENV['YEAR'].presence
    jurisdiction = ENV['JURISDICTION'].presence
    abort 'Set YEAR when specifying JURISDICTION.' if jurisdiction && !year

    cache = CensusRecords::DetailPageCache
    expired = if jurisdiction
                definition = CensusRegistry.for_jurisdiction(jurisdiction, year)
                abort "Unsupported census schedule: #{jurisdiction} #{year}" unless definition

                cache.expire_schedule(definition:)
              elsif year
                abort "Unsupported census year: #{year}" if CensusRegistry.for_year(year).empty?

                cache.expire_year(year:)
              else
                cache.expire_all
              end
    abort 'Census detail cache expiration failed. See the application log.' unless expired
  end

  desc 'Protect overlapping detail page versions during a rolling deploy'
  task mark_deployment: :environment do
    DetailPages::FileStorePriority.mark_deployment(Rails.cache)
  end

  desc 'Expire markers and FileStore entries, then trim oversized caches with invalidated pages first'
  task cleanup: :environment do
    DetailPages::Generations.cleanup
    store = Rails.cache
    FileStoreCleanup.new(store).call if store.is_a?(ActiveSupport::Cache::FileStore)
  end
end
