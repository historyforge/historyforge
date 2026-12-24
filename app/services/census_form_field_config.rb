# frozen_string_literal: true

# Base class for census form configuration. Provides a DSL for describing census forms using "divider" and "input"
# commands. Each registered configuration is a subclass for one census.
class CensusFormFieldConfig
  class_attribute :inputs, :fields, :comments

  # @return [Array<Array>] A blank choice, calendar months, and the schedule's unknown form value.
  def self.calendar_month_choices(abbreviated: false, unknown: 999)
    names = abbreviated ? Date::ABBR_MONTHNAMES : Date::MONTHNAMES
    months = (1..12).map { |month| ["#{month} - #{names[month]}", month] }
    [['Left blank', nil], *months, ['Un - Unknown', unknown]]
  end

  # Adds a field to the census form.
  # @option options [Proc] :record_if Predicate on the record for detail views and public data.
  #   The edit form still presents the field so transcribers can enter applicable answers.
  # @option options [Symbol] :source_role Meaning for historical summaries when the field
  #   name also appears on schedules whose questions have a different meaning.
  # @option options [Boolean] :translate_display (true) Translate a coded answer in legacy display output.
  #   Use false when the grid and CSV should retain the recorded code.
  def self.input(field, **options)
    self.fields ||= []
    self.inputs ||= {}
    fields << field
    options[:inline_label] = 'Yes' if options[:as] == :boolean
    if %i[radio_buttons radio_buttons_other select].include?(options[:as])
      collection = census_record_class.try(:"#{field}_choices")
      options[:collection] ||= collection if collection
    end
    inputs[field] = options
  end

  def self.divider(id, title, **options)
    self.fields ||= []
    self.inputs ||= {}
    # Divider keys are strings, while input keys are symbols.
    key = id.to_s
    fields << key
    inputs[key] = options.merge(as: :divider, label: title)
  end

  def self.options_for(field)
    inputs[field]
  rescue StandardError => error
    Rails.logger.error "*** Field Config Missing for #{field}! ***"
    raise error
  end

  # @param field [Symbol] A field in this schedule.
  # @return [Symbol, nil] Its translation namespace in legacy display output.
  def self.display_code_for(field)
    options = inputs[field]
    return unless options && options.fetch(:translate_display, true)

    code = options[:coded]
    code == true ? field : code.presence
  end

  def self.summary_fields
    inputs.select { |_key, value| value[:as] != :divider && value[:summary] != false }.keys
  end

  def self.editable_fields
    inputs.reject { |_field, options| options[:as] == :divider || options[:view_only] }.keys
  end

  def self.each_search_detail_field
    section = nil
    fields.each do |field|
      options = options_for(field)
      if options[:as] == :divider
        section = field
      elsif !options[:edit_only] && !%w[name census_scope].include?(section)
        yield field, options
      end
    end
  end

  def self.autocomplete_field?(field)
    options = inputs[field]
    options && options[:as].blank? && options[:collection].nil?
  end

  def self.search_value_lookup?(field)
    return false unless autocomplete_field?(field)

    %i[string text].include?(census_record_class.type_for_attribute(field.to_s).type)
  end

  # Form configurations use this model during DSL evaluation to populate coded inputs.
  # @return [Class<CensusRecord>, nil] Nil for the base class and unregistered configurations.
  def self.census_record_class
    CensusRegistry.for_form_fields(self)&.model
  end

  def self.scope_fields_for(year)
    with_options edit_only: true do
      divider :census_scope, 'Census Scope'
      input :page_number, as: :integer, min: 0, max: 10_000, summary: false
      input :page_side, as: :select, summary: false if year > 1870
      input :line_number, as: :integer, min: 0, max: 100, summary: false
      input :county, hint: false, summary: false
      input :city, input_html: { id: 'city' }, required: false, hint: false, summary: false
      input :post_office, summary: false if [1860, 1870].include?(year)
      input :ward, as: :integer, min: 0, max: 10_000, summary: false if year > 1880 && year < 1950
      input :enum_dist, summary: false if year >= 1880
      if year == 1950
        input :institution_name, as: :string, summary: false
        input :institution_type, as: :string, summary: false
      end
      input :locality_id, as: :select, collection: ->(_form) { Locality.all }, required: true, summary: false
      input :street_house_number, summary: false
      input :street_prefix, as: :select, collection: %w[N S E W], summary: false
      input :street_name, input_html: { id: 'street_name' }, summary: false
      input :street_suffix, as: :select, input_html: { id: 'street_suffix' }, summary: false
      input :apartment_number, summary: false
      input :building_id,
            as: :select,
            collection: [],
            input_html: { id: 'building_id' },
            summary: false
      input :ensure_building, as: :boolean, hint: false, summary: false if Setting.can_add_buildings?(year)
      input :dwelling_number, summary: false if year < 1940
      input :family_id, summary: false
      if year < 1870
        input :institution_name, as: :string, summary: false
        input :institution_type, as: :string, summary: false
      elsif year < 1950
        input :institution, as: :string, summary: false
      end
    end
  end

  def self.name_fields
    divider :name, 'Name'
    input :last_name, summary: false
    input :first_name, summary: false
    input :middle_name, summary: false
    input :name_prefix, summary: false
    input :name_suffix, summary: false
  end

  def self.pre_1870_name_fields
    divider :name, 'Name'
    input :first_name, summary: false
    input :middle_name, summary: false
    input :last_name, summary: false
    input :name_prefix, summary: false
    input :name_suffix, summary: false
  end

  def self.additional_fields
    divider :additional, 'Additional'
    input :notes, as: :text, summary: false
    input :person_id,
          summary: false,
          if: ->(form) { form.object.persisted? && form.template.can?(:review, form.object) },
          label: 'Person ID'
  end
end
