# frozen_string_literal: true

require 'rails_helper'
require 'csv'
require 'tmpdir'

RSpec.describe 'CSV download' do
  include_context 'Browser human check'

  # Exercise both automatic POSTs with the same CSRF checks as production.
  around do |example|
    previous = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = previous
  end

  scenario 'passes the human check and automatically downloads the filtered People CSV', :js do
    match = create(:person, first_name: 'Mabel', last_name: 'Harris', birth_year: 1880)
    create(:person, first_name: 'Julia', last_name: 'Carpenter', birth_year: 1881)
    browser = page.driver.browser

    Dir.mktmpdir do |directory|
      browser.execute_cdp('Browser.setDownloadBehavior', behavior: 'allow', downloadPath: directory)
      fields = %w[birth_year name]
      visit people_path
      visit people_path(format: :csv, f: fields, s: { names_last_name_eq: 'Harris' })

      expect(page).to have_css('[role="status"]', text: 'Your download has started.')
      path = File.join(directory, 'historyforge-people.csv')
      rows = page.document.synchronize(errors: [Errno::ENOENT]) { CSV.read(path) }

      expect(rows).to eq([
        ['Birth Year', 'Name', 'ID'],
        ['1880', 'Harris, Mabel', match.id.to_s]
      ])
      page.go_back
      expect(page).to have_current_path(people_path)
      expect(Recaptcha).to have_received(:api_verification_free).once
    ensure
      browser.execute_cdp('Browser.setDownloadBehavior', behavior: 'default')
    end
  end
end
