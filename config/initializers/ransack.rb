# frozen_string_literal: true

Ransack.configure do |config|
  config.options[:sanitize_scope_args] = false
  config.add_predicate 'has_any_term',
                       arel_predicate: 'matches_any',
                       formatter: proc { |v| v.scan(/\"(.*?)\"|(\w+)/).flatten.compact },
                       validator: proc { |v| v.present? },
                       type: :string
  config.add_predicate 'cont_any_term',
                       arel_predicate: 'matches_any',
                       formatter: proc { |v| v.scan(/\"(.*?)\"|(\w+)/).flatten.compact.map{|t| "%#{t}%"} },
                       validator: proc { |v| v.present? },
                       type: :string
  config.add_predicate 'has_every_term',
                       arel_predicate: 'matches_all',
                       formatter: proc { |v| v.scan(/\"(.*?)\"|(\w+)/).flatten.compact },
                       validator: proc { |v| v.present? },
                       type: :string
  config.add_predicate 'cont_every_term',
                       arel_predicate: 'matches_all',
                       formatter: proc { |v| v.scan(/\"(.*?)\"|(\w+)/).flatten.compact.map{|t| "%#{t}%"} },
                       validator: proc { |v| v.present? },
                       type: :string
end

# Keep filter keys stable while making text comparisons case-insensitive.
module CaseInsensitiveTextConditions
  TEXT_TYPES = %i[string text citext].freeze
  VALUE_COMPARISONS = %w[eq not_eq lt lteq gt gteq].freeze

  def attr_value_for_attribute(attribute)
    expression = super
    text_comparison?(attribute) ? lower(expression) : expression
  end

  def formatted_values_for_attribute(attribute)
    values = super
    return values unless text_comparison?(attribute)

    values.is_a?(Array) ? values.map { |value| lower_search_value(value) } : lower_search_value(values)
  end

  private

  def text_comparison?(attribute)
    return false if predicate.case_insensitive || !TEXT_TYPES.include?(attribute.type)

    operation = predicate.arel_predicate
    operation.is_a?(String) &&
      (like_predicate?(operation) || VALUE_COMPARISONS.include?(operation.sub(/_(?:any|all)\z/, '')))
  end

  def lower_search_value(value)
    literal = value.is_a?(Arel::Nodes::Quoted) ? value.value : value
    literal.is_a?(String) ? lower(value) : value
  end

  def lower(expression)
    Arel::Nodes::NamedFunction.new('LOWER', [Arel::Nodes.build_quoted(expression)])
  end
end

Ransack::Nodes::Condition.prepend(CaseInsensitiveTextConditions)

Ransack::Search.class_eval do
  def self.human_attribute_name(attribute)
    attribute.to_s.titleize
  end
end
