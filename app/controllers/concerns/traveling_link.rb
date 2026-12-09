# frozen_string_literal: true

# Loads the selected records for the current operator's traveling link.
module TravelingLink
  extend ActiveSupport::Concern

  SESSION_KEY = :traveling_link

  included do
    helper_method :traveling_person, :traveling_census_record,
                  :can_carry_person?, :can_carry_census_record?, :can_link_traveling_records?
  end

  private

  def traveling_link_selection
    selection = session[SESSION_KEY]
    selection if selection && user_signed_in? && selection['user_id'] == current_user.id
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

    record = traveling_census_lookup(selection['census_year'], selection['census_id'])
    return unless record

    visible = selection.key?('person_id') ? saved_traveling_census_record?(record) : can_carry_census_record?(record)
    record if visible
  end

  def saved_traveling_census_record?(record)
    traveling_person && record.person_id == traveling_person.id && census_record_readable?(record)
  end

  def traveling_census_lookup(year, id)
    year = Integer(year, exception: false)
    return unless id.present? && year

    resource = CensusYears.class_for(year)
    resource.find_by(id:) if resource && can_census?(year)
  end

  def can_carry_person?(person)
    user_signed_in? && can_people? && can?(:read, person) &&
      (can?(:review, CensusRecord) || (can?(:update, CensusRecord) && can?(:update, person)))
  end

  def can_carry_census_record?(record)
    user_signed_in? && can_people? && record.person_id.nil? && census_record_readable?(record) &&
      (can?(:review, record) || (can?(:update, record) && can?(:update, Person)))
  end

  def can_link_traveling_records?(record, person)
    can_carry_person?(person) && census_record_readable?(record) &&
      (can?(:review, record) || (can?(:update, record) && can?(:update, person)))
  end
end
