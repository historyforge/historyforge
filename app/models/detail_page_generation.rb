# frozen_string_literal: true

# == Schema Information
#
# Table name: detail_page_generations
#
#  key        :text             not null, primary key
#  token      :uuid             not null
#  expires_at :timestamptz      not null
#
# Indexes
#
#  index_detail_page_generations_on_expires_at  (expires_at)
#

# One installation, year, schedule or record marker. The HTML lives in Rails.cache.
class DetailPageGeneration < ApplicationRecord
  self.primary_key = :key
end
