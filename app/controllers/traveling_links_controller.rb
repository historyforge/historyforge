# frozen_string_literal: true

# Carries one record through navigation and saves the confirmed census association.
class TravelingLinksController < ApplicationController
  before_action :authenticate_user!

  def create
    if link_params[:person_id].present?
      person = Person.find_by(id: link_params[:person_id])
      return permission_denied unless person && can_carry_person?(person)

      carry(person:)
    else
      record = requested_census_record
      return permission_denied unless record && can_carry_census_record?(record)

      carry(record:)
    end
    return_to_record(person || record)
  end

  def update
    record = requested_census_record
    person = Person.find_by(id: link_params[:person_id])
    return permission_denied unless record && person && can_link_traveling_records?(record, person)

    record.with_lock { save_link(record, person) }
    return_to_record(record)
  end

  def destroy
    session.delete(TravelingLink::SESSION_KEY)
    redirect_back_or_to(root_path, allow_other_host: false, status: :see_other)
  end

  private

  def link_params
    @link_params ||= params.permit(:person_id, :census_id, :census_definition_id)
  end

  def requested_census_record
    traveling_census_lookup(link_params[:census_definition_id], link_params[:census_id])
  end

  def carry(person: nil, record: nil)
    selection = { user_id: current_user.id }
    selection[:person_id] = person.id if person
    selection.merge!(traveling_census_identity(record)) if record
    session[TravelingLink::SESSION_KEY] = selection.stringify_keys
  end

  def selected_pair?(record, person)
    selection = traveling_link_selection
    return false unless selection

    if selection.key?('person_id')
      selection['person_id'] == person.id
    else
      identity = traveling_census_identity(record).stringify_keys
      selection.slice(*identity.keys) == identity
    end
  end

  def save_link(record, person)
    error = link_conflict(record, person)
    return flash[:error] = error if error
    return flash[:error] = record.errors.full_messages.to_sentence unless record.update(person:)

    carry(person:, record:)
    flash[:notice] = "Linked #{traveling_census_label(record)} to #{person.name}."
  end

  def link_conflict(record, person)
    return 'This census record is already linked to a person.' if record.person_id.present?

    'The traveling link changed. Review the records and try again.' unless selected_pair?(record, person)
  end

  def return_to_record(record)
    path = record.is_a?(CensusRecord) ? traveling_census_path(record) : person_path(record)
    redirect_back_or_to(path, allow_other_host: false, status: :see_other)
  end
end
