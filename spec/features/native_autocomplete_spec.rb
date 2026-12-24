# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Native autocomplete" do
  scenario "stored CMS finders work with retired People settings and support keyboard selection and Turbo Back", :js do
    Cms::Page.create!(controller: "HomeController", action: "index", url_path: "/", title: "Home", template: <<~HTML)
      <input type="search" id="search-people-input" placeholder="Type a name here" class="form-control">
      <input type="search" id="search-buildings-input" placeholder="Type an address here" class="form-control">
    HTML
    %w[people_public people_private].each do |key|
      Setting.add(key, group: 'All People', type: :boolean, value: '0')
    end
    person = Person.create!(first_name: "Amy", last_name: "Smith", sex: "F")
    person.names.create!(first_name: "Amy", last_name: "Atwater")
    building = create(:building, :reviewed, addresses: [build(:address, house_number: "92", name: "Foundry", prefix: nil, suffix: "St")])

    visit root_path
    expect(page.evaluate_script("typeof window.jQuery")).to eq("undefined")
    search = find(%q(#search-people-input[role="combobox"]))
    page.execute_script(<<~JS, search)
      arguments[0].focus()
      arguments[0].value = 'Atwater a'
      arguments[0].dispatchEvent(new InputEvent('input', { inputType: 'insertFromPaste', bubbles: true }))
    JS
    expect(page).to have_css('[role="option"]', text: 'Amy Atwater')
    %w[m y].each do |letter|
      search.send_keys(letter)
      expect(page).to have_css('[role="option"]', text: 'Amy Atwater')
    end
    search.send_keys(:arrow_down, :enter)
    expect(page).to have_current_path(person_path(person))

    page.go_back
    expect(page).to have_current_path(root_path)
    expect(page).to have_no_css('.autocomplete-suggestions:not([hidden])')
    building_search = find(%q(#search-buildings-input[role="combobox"]))
    building_search.set("Foundx")
    expect(page).to have_css('#search-buildings-input + [role="status"]', text: 'No matches found.')
    building_search.send_keys(:backspace, 'ry')
    find('[role="option"]', text: "92 Foundry St").click
    expect(page).to have_current_path(building_path(building))
  end
end
