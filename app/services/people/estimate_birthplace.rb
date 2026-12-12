# frozen_string_literal: true

module People
  class EstimateBirthplace
    def self.call(records:)
      records.find { |record| record.pob }&.pob
    end
  end
end
