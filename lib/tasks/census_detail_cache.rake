# frozen_string_literal: true

namespace :census_detail_cache do
  desc 'Expire canonical Census detail documents (set YEAR to limit expiration to one year)'
  task expire: :environment do
    year = ENV['YEAR'].presence
    abort "Unsupported census year: #{year}" if year && !CensusYears::YEARS.map(&:to_s).include?(year)

    cache = CensusRecords::DetailPageCache
    expired = year ? cache.expire_year(year:) : cache.expire_all(recover: true)
    abort 'Census detail cache expiration failed. See the application log.' unless expired
  end

  desc 'Delete Census HTML directories for revisions other than the deployed release'
  task prune_releases: :environment do
    removed = CensusRecords::DetailPageCache.prune_releases
    puts "Removed #{removed} obsolete Census cache directories."
  rescue SystemCallError, IOError => error
    warn "Could not prune obsolete Census cache directories: #{error.message}"
  end

  desc 'Remove expired files from the configured Rails FileStore'
  task cleanup: :environment do
    Rails.cache.cleanup if Rails.cache.is_a?(ActiveSupport::Cache::FileStore)
  end
end
