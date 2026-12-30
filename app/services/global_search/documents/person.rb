# frozen_string_literal: true

module GlobalSearch
  module Documents
    # The editorial name can be fuller than every PersonName. Include the
    # birthplace and authored biography shown on the public Person page.
    class Person < Projection
      def initialize
        super(model: ::Person, source_type: 'person', groups: [
          ['simple', 'A', ::Person::PRIMARY_NAME_ATTRIBUTES],
          ['simple', 'C', [:pob]],
          ['english', 'D', [:description]]
        ])
      end
    end
  end
end
