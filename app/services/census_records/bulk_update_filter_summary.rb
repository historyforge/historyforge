# frozen_string_literal: true

module CensusRecords
  class BulkUpdateFilterSummary
    def initialize(resource_class, criteria)
      @resource_class = resource_class
      @criteria = criteria.with_indifferent_access
    end

    def locality
      @locality ||= Locality.find_by(id: @criteria[:locality_id]) if @criteria[:locality_id]
    end

    def labels
      filters = @criteria[:s].to_h
      quick_filter = CensusRecordSearch::QUICK_FILTERS[@criteria[:scope]&.to_sym]

      labels = []
      labels << "Locality: #{locality&.name || "##{@criteria[:locality_id]}"}" if @criteria[:locality_id]
      labels << "Quick filter: #{quick_filter}" if quick_filter
      labels.concat(summary_rows)
      labels.concat(creator_labels(filters))
      labels.concat(group_members(filters.except(*CreatorFilter::PARAM_KEYS.map(&:to_s))))
    end

    private

    def summary_rows
      @criteria[:summary_rows].to_h.map do |field, row|
        value = CensusRecordSearch::SUMMARY_ROW_LABELS.fetch(row) { row.delete_prefix('value:') }
        "#{Translator.filter(@resource_class, field)}: #{value}"
      end
    end

    def creator_labels(filters)
      creator = CreatorFilter.new(scope: :all, params: filters)
      labels = []
      if creator.creator_selected?
        name = creator.selected_creator_name || "User ##{creator.params[:creator_id]}"
        labels << "Created by #{name}"
      end
      labels << creator.creation_date_label if creator.creation_date_label
      labels
    end

    def group_members(filters)
      members = filters.except('m').flat_map do |predicate, value|
        if predicate == 'g'
          groups = value.is_a?(Hash) ? value.values : Array(value)
          groups.map { |group| "(#{group_members(group).join(' and ')})" }
        else
          describe_condition(predicate, value)
        end
      end
      filters['m'] == 'or' && members.size > 1 ? [members.join(' or ')] : members
    end

    def describe_condition(predicate, value)
      field, operator, choices = descriptions.fetch(predicate) { fallback_description(predicate) }
      return "#{field}: #{operator}" if predicate.match?(/_(?:true|false|null|blank|present)\z/)

      values = value.is_a?(Hash) ? value.values : Array(value)
      displayed_values = values.map { |item| choices.fetch(item.to_s, item) }.join(', ')
      "#{field} #{operator} #{displayed_values}".strip
    end

    def descriptions
      @descriptions ||= begin
        config = "Census#{@resource_class.year}FormFields".constantize
        fields = CensusFiltersGenerator.generate(Jbuilder.new, config).attributes!
        fields.each_value.each_with_object({}) do |field, lookup|
          choices = Array(field['choices']).to_h do |choice|
            label, value = choice.is_a?(Array) ? choice : [choice, choice]
            [value.to_s, label]
          end
          field['scopes'].to_h.each do |predicate, operator|
            lookup[predicate] = [field.fetch('label'), operator, choices]
          end
        end
      end
    end

    def fallback_description(predicate)
      suffix = Ransack::Predicate.detect_from_string(predicate)
      field = suffix ? predicate.delete_suffix("_#{suffix}") : predicate
      operators = {
        'eq' => 'equals', 'not_eq' => 'does not equal', 'eq_any' => 'equals one of',
        'not_eq_all' => 'excludes', 'in' => 'is one of', 'not_in' => 'is not one of',
        'null' => 'is blank', 'not_null' => 'is not blank'
      }
      [Translator.filter(@resource_class, field), operators.fetch(suffix) { suffix.to_s.humanize.downcase }, {}]
    end
  end
end
