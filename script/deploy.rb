#!/usr/bin/env ruby
# Deliberately independent of Rails and its database.
require 'base64'
require 'json'
require 'fileutils'
require 'open3'
require 'shellwords'
require 'tempfile'
require 'time'
require 'uri'

# Stream command output and include the last nonblank lines in failure reports.
# @return [String, nil] failure details, or nil after a successful exit
def command_failure(instance, stage, *command, input: nil)
  recent_output = []
  status = Open3.popen2e(*command) do |stdin, output, process|
    writer = if input
      Thread.new do
        begin
          stdin.write(input)
        rescue Errno::EPIPE
          # The remote command can exit before accepting the payload.
        ensure
          stdin.close
        end
      end
    else
      stdin.close
      nil
    end
    output.each_line do |line|
      puts "#{instance}: #{line.chomp}"
      next if line.strip.empty?

      recent_output << line.chomp
      recent_output.shift if recent_output.size > 3
    end
    writer&.value
    process.value
  end
  return if status.success?

  reason = status.signaled? ? "terminated by signal #{status.termsig}" : "exited with status #{status.exitstatus}"
  (["#{stage} #{reason}"] + recent_output.map { |line| "    #{line}" }).join("\n")
rescue Errno::ENOENT, Errno::EACCES => e
  "#{stage} could not start #{command.first} (#{e.message})"
end

# Apply the checkout's proxy policy through the installation's deploy SSH account.
# @return [String, nil] Failure details, or nil after a successful policy check.
def detail_policy_failure(instance, host, app, hostname, script, templates)
  launcher = 'if [ "$(id -u)" -eq 0 ]; then exec python3 - "$@"; fi; exec sudo -n python3 - "$@"'
  command = ['sh', '-c', launcher, 'historyforge-nginx-policy', app, hostname, templates].shelljoin
  command_failure(instance, 'Nginx detail policy', 'ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=15',
                  host, command, input: script)
end

# Run a Dokku command through the installation's shell account without prompting.
# @return [String, nil] failure details, or nil after a successful exit
def dokku_failure(instance, stage, host, *arguments)
  # Override locale values forwarded by SSH (macOS may send LC_CTYPE=UTF-8).
  command = ['env', 'LANG=C.UTF-8', 'LC_ALL=C.UTF-8', 'LC_CTYPE=C.UTF-8',
             'dokku', *arguments].shelljoin
  command_failure(instance, stage, 'ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=15', host, command)
end

# Verify the public HTTPS route and require the application's expected response.
# @return [String, nil] failure details, or nil if the application responds
def health_check_failure(instance, url, state_dir)
  Tempfile.create('health', state_dir) do |response|
    health_url = "#{url.sub(%r{/$}, '')}/check.txt"
    request_failure = command_failure(instance, "Health check request to #{health_url}",
                                      'curl', '--fail', '--silent', '--show-error', '--max-time', '20',
                                      '--retry', '3', '--output', response.path, health_url)
    request_failure || ("Health check at #{health_url} returned a response without simple_check" unless response.read.include?('simple_check'))
  end
end

root = File.expand_path('..', __dir__)
config = JSON.parse(File.read(ENV.fetch('DEPLOY_CONFIG', File.join(root, 'config/deploy.json'))))
release = ARGV.shift
keep_demo_running = ARGV.delete('--keep-demo-running')
abort 'Supply an immutable IMAGE@sha256:DIGEST release.' unless release&.match?(%r{\A[a-zA-Z0-9][a-zA-Z0-9._:/-]*@sha256:[a-f0-9]{64}\z})
abort 'Release repository does not match configured image.' unless release.split('@').first == config.fetch('image')
installations = config.fetch('installations')
abort 'Inventory must contain unique installation names.' unless installations.map { |i| i.fetch('name') }.uniq.size == installations.size
abort 'Inventory lists the same app more than once.' unless installations.map { |i| i.values_at('host', 'app') }.uniq.size == installations.size
unknown = ARGV - installations.map { |i| i.fetch('name') }
abort "Unknown installations: #{unknown.join(', ')}" unless unknown.empty?
installations = installations.select { |i| ARGV.empty? || ARGV.include?(i.fetch('name')) }
abort 'No installations selected.' if installations.empty?
installations.each do |i|
  %w[name host app url].each { |key| i.fetch(key) }
  abort 'Invalid SSH host.' unless i['host'].match?(/\A[a-zA-Z0-9][a-zA-Z0-9@._-]*\z/)
  abort 'Invalid Dokku app.' unless i['app'].match?(/\A[a-z0-9][a-z0-9-]*\z/)
  url = URI.parse(i['url'])
  abort 'Health URL must use HTTPS and include a hostname.' unless url.is_a?(URI::HTTPS) && url.hostname
  i['hostname'] = url.hostname.downcase
  abort 'Inventory demo setting must be true or false.' unless [true, false].include?(i.fetch('demo', false))
end
policy_script = File.binread(File.join(root, 'script/apply_detail_rate_limit.py'))
policy_templates = Base64.strict_encode64(JSON.generate(%w[http app].to_h do |scope|
  [scope, File.read(File.join(root, "config/nginx/detail-rate-limit-#{scope}.conf"))]
end))
state_dir = ENV.fetch('DEPLOY_STATE_DIR', File.join(root, 'tmp/deploy'))
FileUtils.mkdir_p(state_dir)
$stdout.sync = true
File.open(File.join(state_dir, 'lock'), 'w') do |lock|
  abort 'Another deployment is running from this coordinator.' unless lock.flock(File::LOCK_EX | File::LOCK_NB)
  state_path = File.join(state_dir, 'releases.json')
  state = File.exist?(state_path) ? JSON.parse(File.read(state_path)) : {}
  save = lambda do
    File.write("#{state_path}.tmp", JSON.pretty_generate(state) + "\n")
    File.rename("#{state_path}.tmp", state_path)
  end
  state_lock = Mutex.new
  instance_label = lambda do |installation|
    name, host, app = installation.values_at('name', 'host', 'app')
    "#{name} (#{host}/#{app})"
  end
  deploy = lambda do |installation, label|
    name, host, app, url = installation.values_at('name', 'host', 'app', 'url')
    key = "#{host}/#{app}"
    instance = instance_label.call(installation)
    entry = state_lock.synchronize do
      record = state[key] ||= {}
      record.merge!('desired' => release, 'status' => 'deploying', 'updated_at' => Time.now.utc.iso8601)
      save.call
      puts "#{label}: #{instance} -> #{release}"
      record
    end
    demo = installation.fetch('demo', false)
    begin
      deploy_failure = dokku_failure(instance, 'SSH/Dokku deployment', host, 'git:from-image', app, release)
      if demo && !deploy_failure
        # A new image normally starts the app. An identical image can leave a stopped app down.
        deploy_failure = dokku_failure(instance, 'Dokku demo startup', host, 'ps:start', app)
        unless deploy_failure
          verification_failure = dokku_failure(instance, 'Dokku certificate renewal', host, 'letsencrypt:auto-renew', app)
        end
      end
      unless deploy_failure || verification_failure
        verification_failure = detail_policy_failure(instance, host, app, installation.fetch('hostname'),
                                                     policy_script, policy_templates)
      end
      verification_failure ||= health_check_failure(instance, url, state_dir) unless deploy_failure
    ensure
      if demo && !keep_demo_running
        stop_failure = dokku_failure(instance, 'Dokku demo shutdown', host, 'ps:stop', app)
      end
    end
    failures = [deploy_failure, verification_failure, stop_failure].compact
    state_lock.synchronize do
      if !deploy_failure && !verification_failure
        if entry['successful'] != release
          entry['previous_successful'] = entry['successful']
          entry['successful'] = release
        end
      end
      entry['status'] = if deploy_failure
        'deploy_failed'
      elsif verification_failure
        'verification_failed'
      elsif stop_failure
        'stop_failed'
      else
        'verified'
      end
      entry['updated_at'] = Time.now.utc.iso8601
      save.call
      puts "Verified: #{name} -> #{release}" unless deploy_failure || verification_failure
    end
    failures.map { |failure| "FAILED: #{instance}: #{failure}" }.join("\n") unless failures.empty?
  end

  canary, *remaining = installations
  canary_failure = deploy.call(canary, 'Canary')
  issues = if canary_failure
    [canary_failure] + remaining.map do |installation|
      "SKIPPED: #{instance_label.call(installation)}: canary #{canary.fetch('name')} failed"
    end
  else
    workers = remaining.group_by { |installation| installation.fetch('host') }.values.map do |sites|
      Thread.new do
        failed_name = nil
        sites.filter_map do |installation|
          if failed_name
            "SKIPPED: #{instance_label.call(installation)}: #{failed_name} failed on the same host"
          else
            failure = deploy.call(installation, 'Deploying')
            failed_name = installation.fetch('name') if failure
            failure
          end
        end
      end
    end
    workers.flat_map(&:value)
  end
  abort(['Deployment failed:', *issues, "State: #{state_path}"].join("\n")) unless issues.empty?

  puts "Deployment completed for #{installations.size} installation(s). State: #{state_path}"
end
