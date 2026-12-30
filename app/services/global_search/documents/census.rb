# frozen_string_literal: true

module GlobalSearch
  module Documents
    # Projects one document per reviewed transcription. A census appearance
    # remains its own destination even when linked to a Person or Building.
    class Census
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
        @groups = [
          ['simple', 'A', NAME],
          ['simple', 'A', ADDRESS],
          ['english', 'B', WORK_FIELDS.fetch(definition.id)],
          ['simple', 'C', [:pob]]
        ]
        @type = definition.id
        @model = definition.model
        @table = @model.arel_table
      end

      # @return [Array<String>] Persisted inputs to the vector, identity and review gate.
      def dependencies
        %w[id reviewed_at] + @groups.flat_map(&:last).map(&:to_s)
      end

      # Schedule visibility is enforced when searching. Keep reviewed documents
      # current even when the installation has disabled a schedule.
      #
      # @return [ActiveRecord::Relation] Source and result identities plus a
      #   weighted tsvector for INSERT ... SELECT. Restrict by source id with
      #   where(id: ids) or leave unrestricted for a full schedule rebuild.
      def documents
        @model.accessible_by(Ability.new(nil), :read).select(
          Arel.sql('?::text AS source_type', @type), @table[:id].as('source_id'),
          Arel.sql('?::text AS result_type', @type), @table[:id].as('result_id'),
          search_vector.as('search_vector')
        )
      end

      private

      def search_vector
        vectors = @groups.map { |dictionary, weight, fields| weighted(dictionary, weight, fields) }
        vectors.reduce { |left, right| Arel::Nodes::InfixOperation.new('||', left, right) }
      end

      # concat_ws omits absent parts and yields empty text for an unanswered group.
      def weighted(dictionary, weight, fields)
        columns = fields.map { |field| @table[field] }
        text = Arel::Nodes::NamedFunction.new('concat_ws', [Arel::Nodes.build_quoted(' '), *columns])
        vector = Arel::Nodes::NamedFunction.new('to_tsvector', [Arel::Nodes.build_quoted(dictionary), text])
        Arel::Nodes::NamedFunction.new('setweight', [vector, Arel::Nodes.build_quoted(weight)])
      end
    end
  end
end
