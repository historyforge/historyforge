# frozen_string_literal: true

require 'spec_helper'
require 'open3'

RSpec.describe 'Airbrake configuration' do
  it 'sends notices to the custom project without polling Airbrake for its settings' do
    # Airbrake takes its configuration at boot. Isolate its process-wide notifier.
    env = {
      'RAILS_ENV' => 'test', 'AIRBRAKE_URL' => 'https://errors.example.test',
      'AIRBRAKE_ID' => '1234567890abcdef12345678', 'AIRBRAKE_KEY' => 'test'
    }
    code = <<~'RUBY'
      config = Airbrake::Config.instance
      puts config.error_endpoint
      puts "remote_config=#{config.remote_config}"
    RUBY
    output, errors, status = Open3.capture3(env, RbConfig.ruby, '-r./config/environment', '-e', code)
    expect(status).to be_success, errors
    expect(output).to include('https://errors.example.test/api/v3/projects/1234567890abcdef12345678/notices')
    expect(output).to include('remote_config=false')
  end
end
