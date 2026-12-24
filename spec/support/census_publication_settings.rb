# frozen_string_literal: true

module CensusPublicationSettings
  # Persists visibility for the selected audiences in the example's transaction.
  # A nil audience keeps its existing setting.
  def set_census_publication(year, public: nil, private: nil)
    { public: public, private: private }.each do |audience, enabled|
      next if enabled.nil?

      Setting.find_by!(key: "enabled_#{audience}_#{year}").update!(value: enabled ? '1' : '0')
    end
  end
end
