# frozen_string_literal: true

module GlobalSearch
  module Documents
    # Keep each recorded address together so terms cannot match across years.
    class Address < Projection
      def initialize
        super(model: ::Address, source_type: 'address', destination: ['building', :building_id],
              groups: [['simple', 'A', %i[house_number prefix name suffix city]]])
      end
    end
  end
end
