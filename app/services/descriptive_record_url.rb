# frozen_string_literal: true

# Builds and parses the optional presentation suffix on public record URLs.
module DescriptiveRecordUrl
  RECORD_PARAMETER = /\A([1-9][0-9]*)(?:-[\p{L}\p{M}\p{N}]+(?:-[\p{L}\p{M}\p{N}]+)*)?\z/

  # @param value [String, Integer] The decoded record route parameter.
  # @return [Integer, nil] The authoritative numeric ID, or nil for malformed input.
  def self.record_id(value)
    match = RECORD_PARAMETER.match(value.to_s)
    match[1].to_i if match
  end

  # @param id [Integer] The record's permanent primary key.
  # @param description [String, nil] Display text from the record.
  # @return [String] The ID with a Unicode slug when the description has letters or numbers.
  def self.parameter(id, description)
    slug = description.to_s.unicode_normalize(:nfkc).downcase.scan(/[\p{L}\p{N}][\p{L}\p{M}\p{N}]*/).join('-')
    slug.empty? ? id.to_s : "#{id}-#{slug}"
  end
end
