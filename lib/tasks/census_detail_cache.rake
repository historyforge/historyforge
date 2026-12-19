# frozen_string_literal: true

namespace :census_detail_cache do
  desc 'Expire canonical Census detail documents (set YEAR to limit expiration to one year)'
  task expire: :environment do
    year = ENV['YEAR'].presence
    if year
      abort "Unsupported census year: #{year}" unless CensusYears::YEARS.map(&:to_s).include?(year)

      CensusRecords::DetailPageCache.expire_year(year:)
    else
      CensusRecords::DetailPageCache.expire_all
    end
  end
end
