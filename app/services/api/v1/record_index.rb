# frozen_string_literal: true

module Api
  module V1
    # Filters and pages an already-authorized relation for the public API.
    class RecordIndex
      PRIMARY_NAME_MATCH = <<~SQL.squish.freeze
        concat_ws(' ', NULLIF(name_prefix, ''), first_name, NULLIF(middle_name, ''), last_name, NULLIF(name_suffix, '')) ILIKE ?
      SQL
      SHORT_NAME_MATCH = "concat_ws(' ', first_name, last_name) ILIKE ?".freeze

      DEFAULT_LIMIT = 50
      MAX_LIMIT = 100
      MAX_ID = 2**63 - 1
      PARAMETERS = %w[q locality_id limit cursor].freeze

      InvalidQuery = Class.new(ArgumentError)
      InvalidCursor = Class.new(ArgumentError)
      Page = Data.define(:records, :next_cursor)

      # @param scope [ActiveRecord::Relation] The records already visible to the caller.
      # @param parameters [Hash] Raw query parameters, with string keys and values.
      # @raise [InvalidQuery] If a filter or page size is malformed.
      # @raise [InvalidCursor] If the cursor is invalid or belongs to another resource or filter set.
      def initialize(scope, parameters)
        @scope = scope
        raise InvalidQuery unless (parameters.keys - PARAMETERS).empty?

        @query = search_term(parameters)
        @locality_id = positive_integer(parameters.fetch('locality_id'), MAX_ID) if parameters.key?('locality_id')
        @limit = positive_integer(parameters.fetch('limit', DEFAULT_LIMIT.to_s), MAX_LIMIT)
        @after_id = decode_cursor(parameters.fetch('cursor')) if parameters.key?('cursor')
      end

      # @return [Page] Visible records in ascending ID order and a cursor when more records are available.
      def page
        records = filtered_scope
        records = records.where(id: (@after_id + 1)..) if @after_id
        records = records.reorder(:id).limit(@limit + 1).to_a
        if records.length > @limit
          records.pop
          next_cursor = encode_cursor(records.last.id)
        end
        Page.new(records:, next_cursor:)
      end

      private

      def search_term(parameters)
        return unless parameters.key?('q')

        value = parameters.fetch('q')
        raise InvalidQuery unless value.is_a?(String) && value.valid_encoding? && !value.include?("\0")

        term = value.strip
        raise InvalidQuery if term.length > 100

        term.presence
      end

      def positive_integer(value, maximum)
        raise InvalidQuery unless value.is_a?(String) && value.match?(/\A[0-9]{1,19}\z/)

        number = value.to_i
        raise InvalidQuery unless number.between?(1, maximum)

        number
      end

      def filtered_scope
        scope = @locality_id ? locality_scope : @scope
        return scope unless @query

        pattern = "%#{ActiveRecord::Base.sanitize_sql_like(@query)}%"
        return buildings_matching(scope, pattern) if scope.model == Building
        return people_matching(scope, pattern) if scope.model == Person

        scope.where('searchable_name ILIKE ?', pattern)
      end

      def locality_scope
        return @scope.where(locality_id: @locality_id) unless @scope.model == Person

        local_people = Person.joins(:localities).where(localities: { id: @locality_id }).select(:id)
        @scope.where(id: local_people)
      end

      def buildings_matching(scope, pattern)
        matching_addresses = Address.where(
          "concat_ws(' ', house_number, NULLIF(prefix, ''), name, NULLIF(suffix, '')) ILIKE ?", pattern,
        ).select(:building_id)
        scope.where('buildings.name ILIKE ?', pattern).or(scope.where(id: matching_addresses))
      end

      # @param scope [ActiveRecord::Relation] The visible people after locality filtering.
      # @param pattern [String] Escaped, case-insensitive substring pattern.
      # @return [ActiveRecord::Relation] People with a matching preferred or indexed name.
      def people_matching(scope, pattern)
        preferred = scope.where(PRIMARY_NAME_MATCH, pattern)
        names = PersonName.where('searchable_name ILIKE ?', pattern)
        # The short name can only add a match across the first/last separator.
        if @query.include?(' ')
          preferred = preferred.or(scope.where(SHORT_NAME_MATCH, pattern))
          names = names.or(PersonName.where(SHORT_NAME_MATCH, pattern))
        end

        preferred.or(scope.where(id: names.select(:person_id)))
      end

      # Each registered census owns a distinct table, so cursors cannot cross censuses.
      def cursor_scope
        Digest::SHA256.hexdigest([@scope.model.table_name, @query&.downcase, @locality_id].to_json)
      end

      def verifier
        Rails.application.message_verifier('public-record-index-v1')
      end

      def encode_cursor(last_id)
        verifier.generate([cursor_scope, last_id])
      end

      def decode_cursor(token)
        raise InvalidCursor unless token.is_a?(String) && token.bytesize.between?(1, 1024) && token.ascii_only?

        scope, last_id = verifier.verified(token)
        raise InvalidCursor unless scope == cursor_scope && last_id.is_a?(Integer) && last_id.between?(1, MAX_ID)

        last_id
      end
    end
  end
end
