# frozen_string_literal: true

# Loads the selected records for the current operator's traveling link.
module TravelingLink
  extend ActiveSupport::Concern

  SESSION_KEY = :traveling_link

  included do
    helper_method :traveling_person, :traveling_census_record,
                  :can_carry_person?, :can_carry_census_record?, :can_link_traveling_records?,
                  :traveling_census_identity, :traveling_census_path, :traveling_census_label
  end

  private

  def traveling_link_selection
    selection = session[SESSION_KEY]
    return unless selection && user_signed_in? && selection['user_id'] == current_user.id

    # Year-only and removed schedule selections cannot identify a Census row.
    return if selection.key?('census_id') && !CensusRegistry.find(selection['census_definition_id'])

    selection
  end

  def traveling_person
    return @traveling_person if defined?(@traveling_person)

    person_id = traveling_link_selection&.fetch('person_id', nil)
    person = Person.find_by(id: person_id) if person_id
    @traveling_person = person&.then { |candidate| candidate if can_carry_person?(candidate) }
  end

  def traveling_census_record
    return @traveling_census_record if defined?(@traveling_census_record)

    @traveling_census_record = resolve_traveling_census_record(traveling_link_selection)
  end

  def resolve_traveling_census_record(selection)
    return unless selection&.key?('census_id')

    record = traveling_census_lookup(selection['census_definition_id'], selection['census_id'])
    return unless record

    visible = selection.key?('person_id') ? saved_traveling_census_record?(record) : can_carry_census_record?(record)
    record if visible
  end

  def saved_traveling_census_record?(record)
    traveling_person && record.person_id == traveling_person.id && census_record_readable?(record)
  end

  # @return [CensusRecord, nil] The selected row in the exact readable schedule.
  def traveling_census_lookup(definition_id, id)
    definition = CensusRegistry.find(definition_id)
    row_id = Integer(id.to_s, 10, exception: false)
    return unless definition && row_id&.positive? && can_census?(definition.year)

    definition.model.find_by(id: row_id)
  end

  def traveling_census_identity(record)
    { census_definition_id: record.census_definition.id, census_id: record.id }
  end

  def traveling_census_path(record)
    census_record_path(**record.census_definition.route_options, id: record.id)
  end

  def traveling_census_label(record)
    "#{record.name} (#{record.census_definition.name})"
  end

  def can_carry_person?(person)
    user_signed_in? && can?(:read, person) &&
      (can?(:review, CensusRecord) || (can?(:update, CensusRecord) && can?(:update, person)))
  end

  def can_carry_census_record?(record)
    user_signed_in? && record.person_id.nil? && census_record_readable?(record) &&
      (can?(:review, record) || (can?(:update, record) && can?(:update, Person)))
  end

  def can_link_traveling_records?(record, person)
    can_carry_person?(person) && census_record_readable?(record) &&
      (can?(:review, record) || (can?(:update, record) && can?(:update, person)))
  end
end
