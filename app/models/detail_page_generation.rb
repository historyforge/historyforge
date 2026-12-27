# frozen_string_literal: true

# One installation, year, schedule or record marker. The HTML lives in Rails.cache.
class DetailPageGeneration < ApplicationRecord
  self.primary_key = :key
end
