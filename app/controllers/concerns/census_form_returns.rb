# frozen_string_literal: true

# Returns Census form submissions to their local page, canonicalizing legacy URLs.
module CensusFormReturns
  private

  def redirect_back_from_census_record(record)
    path = census_record_path(**census_definition.route_options, id: record.id)
    legacy_path = legacy_census_record_path(year: census_definition.year, id: record.id)
    redirect_back_to_census(path, legacy_paths: [legacy_path])
  end

  def redirect_back_from_census_search(path)
    year = census_definition.year
    legacy_paths = [legacy_census_records_path(year:), legacy_census_search_path(year:)]
    redirect_back_to_census(path, legacy_paths:)
  end

  def redirect_back_to_census(path, legacy_paths:)
    referrer = URI.parse(request.referer.to_s)
    if (referrer.host.nil? || referrer.host == request.host) && legacy_paths.include?(referrer.path)
      return redirect_to([path, referrer.query].compact.join('?'), allow_other_host: false)
    end

    redirect_back fallback_location: path, allow_other_host: false
  rescue URI::InvalidURIError
    redirect_to path, allow_other_host: false
  end
end
