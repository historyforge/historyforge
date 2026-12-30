# frozen_string_literal: true

module GlobalSearch
  # The vector narrows the candidates. Check separate name fields on the
  # actual spelling so D Drake cannot use Drake twice or match a street.
  class NamePrefixes
    # @return [NamePrefixes, nil] One to three alphabetic parts, with at
    #   least one useful anchor. Initials alone would scan most of the index.
    def self.parse(text, filter: nil)
      return if %w[building photograph].include?(filter)

      parts = text.downcase.scan(/[^.,[:space:]]+/)
      return unless parts.size.between?(1, 3)
      return unless parts.all? { |part| part.match?(/\A[[:alpha:]]+(?:['’][[:alpha:]]+)*\z/) }
      return unless parts.any? { |part| part.scan(/[[:alpha:]]/).size >= 3 }

      new(parts)
    end

    def initialize(parts)
      @parts = parts
    end

    # @return [String] GIN lookup limited to A-weight identity terms.
    def query
      @parts.flat_map { |part| part.scan(/[[:alpha:]]+/) }.map { |token| "'#{token}':*A" }.join(' & ')
    end

    # @return [ActiveRecord::Relation] Restricts an already public document scope.
    def restrict(documents, schedules)
      models = { 'person' => Person, 'person_name' => PersonName }
      schedules.each { |key, access| models[key] = access.definition.model }
      cases = models.map do |key, model|
        name = model.where('id = search_documents.source_id').where(predicate).select('1')
        "WHEN #{ApplicationRecord.connection.quote(key)} THEN EXISTS (#{name.to_sql})"
      end
      documents.where("CASE source_type #{cases.join(' ')} ELSE false END")
    end

    private

    def predicate
      first, middle, last = @parts
      if @parts.one?
        ['first_name ILIKE :part OR last_name ILIKE :part', { part: "#{first}%" }]
      elsif @parts.size == 2
        pair(first, middle)
      else
        sql, binds = pair(first, last)
        ["(#{sql}) AND middle_name ILIKE :middle", binds.merge(middle: "#{middle}%")]
      end
    end

    def pair(left, right)
      ['(first_name ILIKE :a AND last_name ILIKE :b) OR (first_name ILIKE :b AND last_name ILIKE :a)',
       { a: "#{left}%", b: "#{right}%" }]
    end
  end
end
