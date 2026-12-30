# frozen_string_literal: true

module GlobalSearch
  module Documents
    # Projects one document per reviewed transcription. A census appearance
    # remains its own destination even when linked to a Person or Building.
    class Census < Projection
      NAME = %i[name_prefix first_name middle_name last_name name_suffix].freeze
      ADDRESS = %i[street_house_number street_prefix street_name street_suffix].freeze
      OCCUPATION = %i[occupation].freeze
      WORK = %i[occupation industry].freeze
      WORK_FIELDS = {
        'us_federal_1850' => OCCUPATION,
        'us_federal_1860' => OCCUPATION,
        'us_federal_1870' => OCCUPATION,
        'us_federal_1880' => OCCUPATION,
        'us_federal_1900' => WORK,
        'us_federal_1910' => WORK,
        'us_federal_1920' => WORK,
        'us_federal_1930' => WORK,
        'us_federal_1940' => WORK,
        'us_federal_1950' => WORK
      }.freeze

      # @param definition [CensusDefinition] Registered schedule with an explicit field selection.
      # @raise [KeyError] if the schedule has no approved projection
      def initialize(definition)
        # Keep reviewed rows current even while the schedule is disabled.
        # Schedule visibility is enforced when searching.
        super(model: definition.model, source_type: definition.id, gates: [:reviewed_at], groups: [
          ['simple', 'A', NAME],
          ['simple', 'A', ADDRESS],
          ['english', 'B', WORK_FIELDS.fetch(definition.id)],
          ['simple', 'C', [:pob]]
        ])
      end
    end
  end
end
