# frozen_string_literal: true

# The surname-first name used in census records and People search results.
module RecordDisplayName
  # @return [String] The formatted name, or "Name missing" when all parts are blank.
  def self.call(last_name:, first_name:, middle_name: nil, name_prefix: nil, name_suffix: nil)
    surname = [last_name, name_suffix].compact_blank.join(' ')
    given_names = [first_name, middle_name, name_prefix].compact_blank.join(' ')
    [surname, given_names].join(', ').strip.sub(/,$/, '').presence || 'Name missing'
  end
end
