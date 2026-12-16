# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Exploring a census summary' do
  scenario 'keeps the selection when refining a summary and moving between census views', :js do
    locality = create(:locality)
    building = create(:building, :reviewed, locality:)
    create(:census1900_record, locality:, reviewed_at: Time.current, building:, pob: 'Belgium', sex: 'F', first_name: 'Marie')
    create(:census1900_record, locality:, reviewed_at: Time.current, pob: 'Belgium', sex: 'M', first_name: 'Louis')
    create(:census1900_record, locality:, reviewed_at: Time.current, pob: 'France', sex: 'F', first_name: 'Anne')

    visit census_summary_path(year: 1900, facet: 'pob', summary_locality: locality.id)
    find('thead a', text: 'Records', exact_text: false).click
    expect(page).to have_css('thead th[aria-sort="descending"]', text: 'Records')
    click_button 'Add/edit filters'
    click_button 'Add another condition'
    within(all('[data-filter-condition]').last) { find('select.attribute option[value="sex"]').select_option }
    check 'Female'
    click_button 'Apply filters'

    expect(page).to have_css('#attribute-filters', text: 'Female')
    find('a[aria-label="View records for Belgium"]').click
    expect(page).to have_content('1 matching record')
    expect(page).to have_css('[role="group"][aria-label="Census summary filters"]', text: 'Belgium')
    within('.pills') do
      expect(page).to have_link('Summary')
      click_button 'Map'
    end

    expect(page).to have_current_path(forge_path, ignore_query: true)
    expect(page).to have_no_link('View matching records')
    find('#forge-sidebar-right-toggle').click
    within('#forge-right-col') { click_link 'Back to 1900 List' }
    expect(page).to have_current_path(census_records_path(year: 1900), ignore_query: true)
    expect(page).to have_content('1 matching record')
    within('.pills') { click_button 'Map' }

    find('#forge-sidebar-right-toggle').click
    expect(page).to have_content('Found 1 person in 1 building.')
    within('#forge-right-col') { click_link 'Summarize these records' }
    expect(page).to have_select('Summarize by', selected: 'Place of Birth')
    expect(page).to have_css('thead th[aria-sort="descending"]', text: 'Records')

    find('#attribute-filters button[data-edit-scope="sex_in"]').click
    uncheck 'Female'
    check 'Male'
    click_button 'Apply filters'
    expect(page).to have_css('#attribute-filters', text: 'Male')
    expect(page).to have_css('tbody td', exact_text: '1')
    find('button[aria-label="Remove Sex filter"]').click
    expect(page).to have_css('tbody td', exact_text: '2')
  end

  scenario 'returns to the original summary after changing filters on the map', :js do
    locality = create(:locality)
    building = create(:building, :reviewed, locality:)
    %w[F M].each do |sex|
      create(:census1900_record, locality:, building:, reviewed_at: Time.current, pob: 'Belgium', sex:)
    end
    summary = census_summary_path(year: 1900, facet: 'pob', order: 'count_desc', summary_locality: locality.id)

    visit summary
    select 'Sex', from: 'Split by'
    expect(page).to have_checked_field('chart_mode_percent', visible: :all)
    expect(split_chart_scale).to eq([true, 100])
    expect(page).to have_css('tbody td', exact_text: '1 (50%)', count: 2)
    find('label[for="chart_mode_grouped"]').click
    expect(page).to have_current_path(/chart_mode=grouped/)
    expect(split_chart_scale).to eq([false, nil])
    find('label[for="chart_mode_stacked"]').click
    expect(page).to have_current_path(/chart_mode=stacked/)
    expect(split_chart_scale).to eq([true, nil])
    summary = URI.parse(page.current_url).request_uri
    within('.pills') { click_button 'Map' }
    find('#forge-sidebar-right-toggle').click
    within('#forge-right-col') { click_button "Locality is one of #{locality.name}" }
    within('#newAttributeFilter') do
      expect(page).to have_checked_field(locality.name)
      uncheck locality.name
      click_button 'Cancel'
    end
    expect(page).to have_button("Locality is one of #{locality.name}")
    click_button 'Add/edit filters'
    within('#newAttributeFilter') do
      click_button 'Add another condition'
      within(all('[data-filter-condition]').last) { find('select.attribute option[value=sex]').select_option }
      check 'Female'
      click_button 'Apply filters'
    end

    within('#forge-right-col') do
      expect(page).to have_content('Found 1 person in 1 building.')
      expect(URI.parse(find_link('Back to 1900 Summary')[:href]).request_uri).to eq(summary)
      expect(find_link('View matching records')[:href]).to include('sex_in')
      click_link 'Summarize these records'
    end
    expect(page).to have_select('Split by', selected: 'Sex')
    expect(page).to have_checked_field('chart_mode_stacked', visible: :all)
    expect(page).to have_css('tbody td', exact_text: '1 (100%)')
    page.go_back
    find('#forge-sidebar-right-toggle').click
    click_link 'Back to 1900 Summary'
    expect(page).to have_current_path(summary)
    expect(page).to have_checked_field('chart_mode_stacked', visible: :all)
    expect(page).to have_css('tbody td', exact_text: '1 (50%)', count: 2)

    click_link 'Clear chart split'
    expect(page).to have_select('Split by', selected: 'None')
    expect(page).to have_no_css('input[type="radio"][name="chart_mode"]', visible: :all)
    expect(page).to have_no_link('Clear chart split')
    expect(page).to have_select('Summarize by', selected: 'Place of Birth')
    expect(page).to have_css('#attribute-filters', text: locality.name)
    expect(page).to have_css('thead th[aria-sort="descending"]', text: 'Records')
  end

  def split_chart_scale
    canvas = find('[data-controller="census-summary-chart"] canvas[width]')
    page.evaluate_async_script(<<~JS, canvas)
      const [canvas, done] = arguments
      import(canvas.parentElement.dataset.censusSummaryChartUrl).then(({ Chart }) => {
        const { stacked, max } = Chart.getChart(canvas).options.scales.x
        done([stacked, max])
      })
    JS
  end
end
