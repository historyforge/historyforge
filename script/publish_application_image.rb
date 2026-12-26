require 'open3'
require_relative 'ghcr_release'

repository = 'ghcr.io/historyforge/historyforge'
revision = ENV.fetch('RELEASE_REVISION')
credentials = [ENV.fetch('GITHUB_ACTOR'), ENV.delete('GHCR_TOKEN') || abort('Missing GHCR publisher token.')]
head, status = Open3.capture2('git', 'rev-parse', 'HEAD')
abort 'The application checkout does not match the checked commit.' unless status.success? && head.strip == revision

image = GhcrRelease.new(repository, revision)
release = image.resolve(credentials: credentials)
if release
  result = 'Reused existing release'
else
  tag = image.tagged_image
  abort 'Application image build failed.' unless system({'PLATFORM' => 'linux/amd64', 'PRECOMPILE_ASSETS' => 'docker'}, 'bin/image-build', tag)
  abort 'Application image smoke test failed.' unless system('bin/image-smoke', tag)
  login_status = Open3.popen2('docker', 'login', 'ghcr.io', '--username', credentials[0], '--password-stdin') do |stdin, stdout, wait|
    stdin.puts credentials[1]
    stdin.close
    puts stdout.read
    wait.value
  end
  abort 'Unable to log in to GHCR.' unless login_status.success?
  abort 'Application image push failed.' unless system('docker', 'push', tag)

  release = image.resolve(credentials: credentials)
  abort "GHCR did not return the published image for #{tag}." unless release
  result = 'Published release'
end

File.open(ENV.fetch('GITHUB_OUTPUT'), 'a') { |output| output.puts "release=#{release}" }
puts "#{result}: #{release}"
File.open(ENV.fetch('GITHUB_STEP_SUMMARY'), 'a') do |summary|
  summary.puts "#{result} for `#{image.tagged_image}`: `#{release}`"
end
