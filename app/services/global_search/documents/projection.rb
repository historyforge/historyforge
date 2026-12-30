# frozen_string_literal: true

module GlobalSearch
  module Documents
    # One eligible source row contributes one weighted document. Only the
    # result identity is shared across spelling variants of the same Person.
    class Projection
      # @param groups [Array<Array>] Dictionary, weight and source columns per group.
      # @param gates [Array<Symbol>] Additional columns affecting eligibility.
      # @param destination [Array(String, Symbol)] Result type and column containing its ID.
      def initialize(model:, source_type:, groups:, gates: [], destination: [source_type, :id])
        @model = model
        @table = model.arel_table
        @source_type = source_type
        @groups = groups
        @gates = gates
        @result_type, @result_key = destination
      end

      # @return [Array<String>] Columns affecting text, eligibility or either identity.
      def dependencies
        ([:id, @result_key] + @gates + @groups.flat_map(&:last)).map(&:to_s).uniq
      end

      # @return [ActiveRecord::Relation] Projection for INSERT ... SELECT.
      #   Restrict by source IDs with where(id: ids) or use all rows for rebuild.
      def documents
        eligible.select(
          Arel.sql('?::text AS source_type', @source_type), @table[:id].as('source_id'),
          Arel.sql('?::text AS result_type', @result_type), @table[@result_key].as('result_id'),
          search_vector.as('search_vector')
        )
      end

      private

      def eligible
        @model.accessible_by(Ability.new(nil), :read)
      end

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
