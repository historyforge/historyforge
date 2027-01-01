# frozen_string_literal: true

module GlobalSearch
  module Documents
    # Each source row contributes one weighted document. Names and
    # addresses share a destination with their parent, never a text vector.
    class Projection
      # @param groups [Array<Array>] Dictionary, weight and source columns per group.
      # @param destination [Array(String, Symbol)] Result type and column containing its ID.
      def initialize(model:, source_type:, groups:, destination: [source_type, :id])
        @model = model
        @table = model.arel_table
        @source_type = source_type
        @groups = groups
        @result_type, @result_key = destination
      end

      # @return [Array<String>] Columns affecting text or either identity.
      def dependencies
        ([:id, @result_key] + @groups.flat_map(&:last)).map(&:to_s).uniq
      end

      # Check the original spelling for a proposed correction. English
      # lexemes alone may be stems that nobody wrote (e.g. "bridg").
      # @return [ActiveRecord::Relation] Correlated witness for an already authorized document.
      def spelling_witness
        text = joined_text(@groups.flat_map(&:last))
        @model.where(@table[:id].eq(Arel.sql('visible.source_id')))
              .where(@table[@result_key].eq(Arel.sql('visible.result_id')))
              .where("to_tsvector('simple', #{text.to_sql}) @@ plainto_tsquery('simple', edits.word)")
              .select('1')
      end

      # @return [ActiveRecord::Relation] Projection for INSERT ... SELECT.
      #   Restrict by source IDs with where(id: ids) or use all rows for rebuild.
      def documents
        @model.select(
          Arel.sql('?::text AS source_type', @source_type), @table[:id].as('source_id'),
          Arel.sql('?::text AS result_type', @result_type), @table[@result_key].as('result_id'),
          search_vector.as('search_vector')
        )
      end

      private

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
