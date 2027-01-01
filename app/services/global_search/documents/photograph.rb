# frozen_string_literal: true

module GlobalSearch
  module Documents
    # Only text shown on the public photograph page. Media#searchable_text
    # includes reviewer metadata and names copied from linked records.
    class Photograph < Projection
      def initialize
        super(model: ::Photograph, source_type: 'photograph', groups: [
          ['simple', 'A', [:caption]],
          ['english', 'D', [:description]]
        ])
      end
    end
  end
end
