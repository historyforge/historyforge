# frozen_string_literal: true

module GlobalSearch
  module Documents
    # Only the reviewed name. Address history has its own source rows.
    class Building < Projection
      def initialize
        super(model: ::Building, source_type: 'building', gates: [:reviewed_at],
              groups: [['simple', 'A', [:name]]])
      end
    end
  end
end
