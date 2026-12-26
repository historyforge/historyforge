# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Combining building records' do
  let(:locality) { create(:locality) }
  let(:unit_a) { dwelling('14', former_number: '4') }
  let(:unit_b) { dwelling('16', former_number: '6') }
  let(:combined) { dwelling('15') }
  let(:label_a) { '14 Cedar Ave (also recorded as 4 Mill St)' }
  let(:label_b) { '16 Cedar Ave (also recorded as 6 Mill St)' }

  scenario 'suggestions appear immediately inside the dialog and typed results are capped at five', :js do
    source = unit_a
    7.times do |index|
      dwelling((index + 20).to_s)
      create(:building, :reviewed, locality:, lat: 42, lon: -77, addresses: [
        build(:address, house_number: (index + 30).to_s, prefix: nil, name: 'Juniper', suffix: 'St', city: nil),
      ])
    end
    sign_in create(:builder)
    visit edit_building_path(source)
    click_button 'Record a combination'

    within('dialog[open]') do
      expect(page).to have_css('input + [role=listbox] [role=option]', text: 'Cedar', count: 5)
      expect(page.evaluate_script(<<~JS)).to be(true)
        (() => {
          const dialog = document.querySelector('dialog[open]');
          const list = dialog.querySelector('[role=listbox]');
          const cancel = dialog.querySelector('button[data-action="later-building-picker#cancel"]');
          return list.getBoundingClientRect().bottom <= cancel.getBoundingClientRect().top &&
                 cancel.getBoundingClientRect().bottom <= dialog.getBoundingClientRect().bottom;
        })()
      JS

      fill_in 'Find the later building', with: 'Juniper'
      expect(page).to have_css('input + [role=listbox] [role=option]', text: 'Juniper', count: 5)
      expect(page).to have_css('[role=option]', count: 5)
    end
  end

  scenario 'an editor records the combination once and a guest follows evidence and links in both directions', :js do
    alice = census_record(1910, unit_a, 'Alice', '4', 'Mill', 'St')
    beatrice = census_record(1910, unit_b, 'Beatrice', '6', 'Mill', 'St')
    celia = census_record(1920, combined, 'Celia', '15', 'Cedar', 'Ave')

    sign_in create(:builder)
    visit edit_building_path(unit_a)
    click_button 'Record a combination'
    fill_in 'Find the later building', with: '15 Cedar Ave'
    find('[role=option]', exact_text: '15 Cedar Ave').click
    fill_in 'First year recorded as one dwelling', with: '2101'
    click_button 'Done'
    expect(page).to have_css('dialog[open] input[type=number]:out-of-range')
    expect(unit_a.reload.combined_into_id).to be_nil
    fill_in 'First year recorded as one dwelling', with: '1920'
    click_button 'Done'
    expect(page).to have_no_css('dialog[open]')
    expect(page).to have_current_path(edit_building_path(unit_a))
    within('.address-history-rows > .later-building-row:has(+ #building-addresses)') do
      expect(page).to have_text('Combined into 15 Cedar Ave')
      expect(page).to have_no_link(href: building_path(combined))
      expect(page).to have_text('First year recorded as one dwelling: 1920')
    end
    expect(unit_a.reload.combined_into_id).to be_nil
    submit_building_form
    expect(unit_a.reload).to have_attributes(combined_into: combined, combined_year: 1920)

    visit edit_building_path(combined)
    click_button 'Edit combination'
    expect(page).to have_css('dialog[open]', text: 'Which buildings were combined?')
    expect(page).to have_css('ul[aria-label="Selected earlier buildings"] li', text: label_a)
    search = find_field('Find an earlier dwelling')
    search.click
    expect(page).to have_css('[role=option]', exact_text: label_b)
    expect(page).to have_no_css('[role=option]', exact_text: label_a)
    pick_address('6 Mill St', label_b)
    save_building
    expect(combined.reload.incoming_history.map { |link| [link.predecessor_id, link.transition_type, link.effective_year] })
      .to contain_exactly([unit_a.id, 'combination', 1920], [unit_b.id, 'combination', 1920])

    click_link 'Edit'
    expect(page).to have_button('Record a split')
    expect(page).to have_button('Record a combination')
    within('.address-history-rows > #building-addresses + #earlier-buildings') do
      expect(page).to have_text('First year recorded as one dwelling 1920.')
      click_button 'Edit combination'
    end
    expect(page).to have_field('First year recorded as one dwelling', with: '1920')
    within('ul[aria-label="Selected earlier buildings"]') do
      expect(page).to have_text(label_a)
      expect(page).to have_text(label_b)
    end

    visit edit_building_path(unit_a)
    expect(page).to have_no_button('Record a combination')
    expect(page).to have_button('Record a split')
    within('.address-history-rows > .later-building-row:has(+ #building-addresses)') do
      expect(page).to have_text('Combined into 15 Cedar Ave')
      expect(page).to have_no_link('Combined into 15 Cedar Ave')
    end
    result_tab = window_opened_by { click_link 'View building (new tab)', href: building_path(combined) }
    within_window(result_tab) do
      expect(page).to have_current_path(building_path(combined))
      expect(page).to have_css('#building-details', text: '15 Cedar Ave')
    end
    result_tab.close
    expect(page).to have_current_path(edit_building_path(unit_a))

    using_session(:guest) do
      visit building_path(combined)
      expect(page).to have_css('.card-header h2', exact_text: '1910', count: 2)
      expect(page).to have_css('.card-header h2', exact_text: '1920', count: 1)
      expect_household(alice, '4 Mill St', unit_a)
      expect_household(beatrice, '6 Mill St', unit_b)
      expect_household(celia, '15 Cedar Ave')
      expect(page).to have_link(celia.name, href: polymorphic_path(celia), count: 1)

      [unit_a, unit_b].each do |unit|
        click_link "Combined from #{unit.name}"
        expect(page).to have_current_path(building_path(unit))
        expect(page).to have_no_link(href: polymorphic_path(celia))
        click_link 'Combined into 15 Cedar Ave'
        expect(page).to have_current_path(building_path(combined))
        # The cached preview also shows 1920. Let Turbo finish replacing it before the next click.
        expect(page).to have_no_css('html[aria-busy="true"]')
        expect(page).to have_css('.card-header h2', exact_text: '1920')
      end
    end

    expect([alice.reload.building_id, beatrice.reload.building_id, celia.reload.building_id])
      .to eq([unit_a.id, unit_b.id, combined.id])
  end

  scenario 'the earlier editor can cancel, change, or remove its link without changing another unit', :js do
    other_result = dwelling('17')
    link(unit_a, 1920)
    link(unit_b, 1920)
    sign_in create(:builder)
    visit edit_building_path(unit_a)

    click_button 'Edit combination link'
    expect(page).to have_field('Find the later building', with: '15 Cedar Ave')
    expect(page).to have_field('First year recorded as one dwelling', with: '1920')
    fill_in 'First year recorded as one dwelling', with: '1930'
    click_button 'Cancel'

    within('.address-history-rows') { expect(page).to have_text('First year recorded as one dwelling: 1920') }
    click_button 'Edit combination link'
    expect(page).to have_field('First year recorded as one dwelling', with: '1920')
    fill_in 'Find the later building', with: '17 Cedar Ave'
    find('[role=option]', exact_text: '17 Cedar Ave').click
    fill_in 'First year recorded as one dwelling', with: '1930'
    click_button 'Done'
    within('.address-history-rows') do
      expect(page).to have_text('Combined into 17 Cedar Ave')
      expect(page).to have_no_link('View building (new tab)')
    end
    submit_building_form
    expect(unit_a.reload).to have_attributes(combined_into: other_result, combined_year: 1930)
    expect(combined.reload.combined_from.pluck(:id, :combined_year)).to eq([[unit_b.id, 1920]])

    expect(page).to have_current_path(building_path(unit_a))
    visit edit_building_path(unit_a)
    click_button 'Edit combination link'
    click_button 'Remove link'
    expect(page).to have_no_css('dialog[open]')
    expect(page).to have_button('Record a combination')
    expect(page).to have_no_text('Combined into 17 Cedar Ave')
    expect(page).to have_no_link(href: building_path(other_result))
    expect(unit_a.reload.combined_into).to eq(other_result)
    submit_building_form

    expect(unit_a.reload).to have_attributes(combined_into_id: nil, combined_year: nil)
    expect(combined.reload.combined_from.pluck(:id, :combined_year)).to eq([[unit_b.id, 1920]])
  end

  scenario 'an editor can add a split to a building with a recorded combination', :js do
    split_parent = unit_b
    link(unit_a, 1920)
    sign_in create(:builder)
    visit edit_building_path(combined)
    click_button 'Record a split'
    fill_in 'Which building did it split off from?', with: '6 Mill St'
    find('[role=option]', exact_text: label_b).click
    fill_in 'First year recorded separately', with: '1890'
    save_building

    expect(combined.reload).to have_attributes(parent: split_parent, hive_year: 1890)
    expect(unit_a.reload).to have_attributes(combined_into: combined, combined_year: 1920)
  end

  scenario 'an editor can correct the year and remove one selected unit', :js do
    link(unit_a, 1920)
    link(unit_b, 1920)
    beatrice = census_record(1910, unit_b, 'Beatrice', '6', 'Mill', 'St')
    sign_in create(:builder)
    visit edit_building_path(combined)
    click_button 'Edit combination'
    within(find('li', text: label_b)) { click_button 'Remove' }
    fill_in 'First year recorded as one dwelling', with: '1919'
    save_building
    expect(unit_a.reload).to have_attributes(combined_into: combined, combined_year: 1919)
    expect(unit_b.reload).to have_attributes(combined_into_id: nil, combined_year: nil)

    using_session(:guest) do
      visit building_path(combined)
      expect(page).to have_no_link('Combined from 16 Cedar Ave')
      expect(page).to have_no_link(href: polymorphic_path(beatrice))
      visit building_path(unit_b)
      expect(page).to have_no_link('Combined into 15 Cedar Ave')
      expect(page).to have_link(beatrice.name, href: polymorphic_path(beatrice))
    end
    expect(beatrice.reload.building).to eq(unit_b)
  end

  scenario 'removing the last combination link restores both actions and keeps census rows in place', :js do
    link(unit_a, 1920)
    citation = census_record(1910, unit_a, 'Alice', '4', 'Mill', 'St')
    sign_in create(:builder)

    visit edit_building_path(combined)
    within('.address-history-rows #earlier-buildings') { click_button 'Edit combination' }
    within('dialog[open]') { click_button 'Remove' }
    click_button 'Done'
    within('.address-history-rows #earlier-buildings') { expect(page).to have_no_button('Edit combination') }
    within('.address-history-actions') { expect(page).to have_button('Record a split') }
    within('.form-actions') { click_button 'Save', exact: true }
    expect(page).to have_content('Building updated.')
    expect(combined.reload.incoming_history).to be_empty
    expect(unit_a.reload.outgoing_history).to be_empty
    expect(citation.reload.building).to eq(unit_a)

    visit edit_building_path(unit_a)
    expect(page).to have_no_css('.later-building-row')
    within('.address-history-actions') { expect(page).to have_button('Record a combination') }
  end

  scenario 'existing transitions with different years remain editable', :js do
    link(unit_a, 1920)
    combined.update!(parent: unit_b, hive_year: 1890)
    earlier = census_record(1910, unit_a, 'Earlier', '4', 'Mill', 'St')
    separate = census_record(1910, combined, 'Separate', '15', 'Cedar', 'Ave')
    past = census_record(1910, unit_b, 'Past', '6', 'Mill', 'St')
    sign_in create(:builder)
    visit edit_building_path(combined)
    expect(page).to have_no_button('Record a split')
    within(find('.earlier-building-row[data-transition-type="split"]', text: 'Split off from')) do
      click_button 'Edit split'
    end
    within(find('dialog[open]')) { fill_in 'First year recorded separately', with: '1900' }
    save_building

    expect(combined.reload.incoming_history.map { |link| [link.predecessor_id, link.transition_type, link.effective_year] })
      .to contain_exactly([unit_a.id, 'combination', 1920], [unit_b.id, 'split', 1900])
    using_session(:guest) do
      visit building_path(combined)
      expect_household(earlier, '4 Mill St', unit_a)
      expect_household(separate, '15 Cedar Ave')
      expect(page).to have_no_link(href: polymorphic_path(past))
    end
  end

  scenario 'an older edit cannot remove a predecessor added after the form opened' do
    link(unit_a, 1920)
    sign_in create(:builder)
    visit edit_building_path(combined)
    link(unit_b, 1920)
    within('.form-actions') { click_button 'Save', exact: true }
    expect(page).to have_text('Predecessors changed while you were editing')
    within('.form-actions') { click_button 'Save', exact: true }
    expect(page).to have_text('Predecessors changed while you were editing')
    expect(combined.reload.incoming_history.map(&:predecessor_id)).to contain_exactly(unit_a.id, unit_b.id)
  end

  scenario 'guests only see readable predecessors and enabled census years' do
    link(unit_a, 1920)
    link(unit_b, 1920)
    alice = census_record(1910, unit_a, 'Alice', '4', 'Mill', 'St')
    beatrice = census_record(1910, unit_b, 'Beatrice', '6', 'Mill', 'St')
    unit_b.update!(reviewed_at: nil)

    visit building_path(combined)
    expect_household(alice, '4 Mill St', unit_a)
    expect(page).to have_no_link(href: building_path(unit_b))
    expect(page).to have_no_link(href: polymorphic_path(beatrice))
    expect(page).to have_no_content('6 Mill St')

    Setting.find_by!(key: 'enabled_public_1910').update!(value: '0')
    Setting.expire_cache
    visit building_path(combined)
    expect(page).to have_link('Combined from 14 Cedar Ave', href: building_path(unit_a))
    expect(page).to have_no_link(href: polymorphic_path(alice))
  end

  scenario 'an unknown cutoff links the buildings without importing census households' do
    link(unit_a, nil)
    link(unit_b, nil)
    alice = census_record(1910, unit_a, 'Alice', '4', 'Mill', 'St')
    celia = census_record(1910, combined, 'Celia', '15', 'Cedar', 'Ave')

    visit building_path(combined)
    expect(page).to have_no_content('First year recorded as one dwelling')
    expect_household(celia, '15 Cedar Ave')
    expect(page).to have_no_link(href: polymorphic_path(alice))
    click_link 'Combined from 14 Cedar Ave'
    expect(page).to have_link('Combined into 15 Cedar Ave', href: building_path(combined))
  end

  def dwelling(number, former_number: nil)
    addresses = [build(:address, prefix: nil, city: nil, house_number: number, name: 'Cedar', suffix: 'Ave')]
    if former_number
      addresses << build(:address, is_primary: false, prefix: nil, city: nil, house_number: former_number, name: 'Mill', suffix: 'St')
    end
    create(:building, :reviewed, locality:, name: "#{number} Cedar Ave", addresses:, building_type_ids: [3], year_latest: nil)
  end

  def census_record(year, building, name, street_house_number, street_name, street_suffix)
    create(:"census#{year}_record", building:, locality:, first_name: name, middle_name: nil, last_name: 'Green',
           family_id: 1, sex: 'F', reviewed_at: Time.current, street_house_number:, street_name:, street_suffix:)
  end

  def link(predecessor, effective_year)
    predecessor.update!(combined_into: combined, combined_year: effective_year)
  end

  def pick_address(term, label)
    search = find_field('Find an earlier dwelling')
    scroll_to(search, align: :center)
    search.set(term)
    find('[role=option]', exact_text: label).click
  end

  def save_building
    click_button 'Done'
    expect(page).to have_no_css('dialog[open]')
    submit_building_form
  end

  def submit_building_form
    within('.form-actions') { click_button 'Save', exact: true }
    expect(page).to have_content('Building updated.')
  end

  def expect_household(record, address, origin = nil)
    header = find('.card-header', text: /\A#{record.year}\s+#{Regexp.escape(address)}/)
    expect(header).to have_link(origin.name, href: building_path(origin)) if origin
    expect(header.find(:xpath, '..')).to have_link(record.name, href: polymorphic_path(record))
  end
end
