# frozen_string_literal: true

require 'rails_helper'
require 'csv'
require 'tmpdir'

RSpec.describe 'CSV download' do
  include_context 'CSV download verification'

  scenario 'automatically verifies and downloads the filtered People CSV', :js do
    sign_in create(:active_user)
    match = create(:person, first_name: 'Mabel', last_name: 'Harris', birth_year: 1880)
    create(:person, first_name: 'Julia', last_name: 'Carpenter', birth_year: 1881)
    browser = page.driver.browser

    Dir.mktmpdir do |directory|
      browser.execute_cdp('Browser.setDownloadBehavior', behavior: 'allow', downloadPath: directory)
      script = browser.execute_cdp('Page.addScriptToEvaluateOnNewDocument', source: <<~JS).fetch('identifier')
        window.grecaptcha = {
          ready(callback) { callback() },
          execute(siteKey, { action }) {
            if (siteKey !== 'test-site-key' || action !== 'csv_download') {
              throw new Error('Unexpected reCAPTCHA site key or action')
            }
            return Promise.resolve(#{csv_token.to_json})
          }
        }
      JS

      fields = %w[birth_year name]
      visit people_path(format: :csv, f: fields, s: { names_last_name_eq: 'Harris' })

      expect(page).to have_css('[role="status"]', text: 'Your download has started.')
      path = File.join(directory, 'historyforge-people.csv')
      rows = page.document.synchronize(errors: [Errno::ENOENT]) { CSV.read(path) }

      expect(rows).to eq([
        ['Birth Year', 'Name', 'ID'],
        ['1880', 'Harris, Mabel', match.id.to_s]
      ])
    ensure
      begin
        browser.execute_cdp('Page.removeScriptToEvaluateOnNewDocument', identifier: script) if script
      ensure
        browser.execute_cdp('Browser.setDownloadBehavior', behavior: 'default')
      end
    end
  end
end
