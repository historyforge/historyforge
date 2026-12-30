# frozen_string_literal: true

module GlobalSearch
  module Documents
    # One eligible source row contributes one weighted document. Names and
    # addresses share a destination with their parent, never a text vector.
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

      # Check the original spelling for a proposed correction. English
      # lexemes alone may be stems that nobody wrote (e.g. "bridg").
      # @return [ActiveRecord::Relation] Correlated witness for a public document.
      def spelling_witness
        text = joined_text(@groups.flat_map(&:last))
        eligible.where(@table[:id].eq(Arel.sql('visible.source_id')))
                .where(@table[@result_key].eq(Arel.sql('visible.result_id')))
                .where("to_tsvector('simple', #{text.to_sql}) @@ plainto_tsquery('simple', edits.word)")
                .select('1')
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
      def joined_text(fields)
        columns = fields.map { |field| @table[field] }
        Arel::Nodes::NamedFunction.new('concat_ws', [Arel::Nodes.build_quoted(' '), *columns])
      end

      def weighted(dictionary, weight, fields)
        text = joined_text(fields)
        vector = Arel::Nodes::NamedFunction.new('to_tsvector', [Arel::Nodes.build_quoted(dictionary), text])
        Arel::Nodes::NamedFunction.new('setweight', [vector, Arel::Nodes.build_quoted(weight)])
      end
    end
  end
end
