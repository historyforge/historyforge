# frozen_string_literal: true

RSpec.shared_context 'Census transcription' do
  # Exercise the header Save from a field far down the form, then verify the
  # redirected detail and the original building link before reviewing the row.
  def save_census_surname(record, surname)
    building_id = record.building_id
    expect(building_id).to be_present
    expect(page).to have_select('building_id', selected: record.building.street_address_for_building_id(record.year))
    # Position the input before focus so Chrome's smooth scroll cannot move the header Save target.
    scroll_to(find_field('Last Name'), align: :center)
    fill_in 'Last Name', with: surname
    expect(page).to have_field('Last Name', with: surname)

    save_census_edit(record)
    expect(page).to have_css('h1', text: surname)
    expect(record.reload).to have_attributes(last_name: surname, building_id:, reviewed_at: nil)
  end

  def save_census_edit(record)
    save = find('button[form="edit_census_record"]', text: 'Save')
    scroll_to(save, align: :center)
    save.click
    expect(page).to have_current_path(polymorphic_path(record), ignore_query: true)
  end
end
