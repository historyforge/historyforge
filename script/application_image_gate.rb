require 'json'
require 'open3'

module ApplicationImageGate
  REPOSITORY = 'historyforge/historyforge'.freeze
  BRANCH = 'master'.freeze
  CHECKS_PATH = '.github/workflows/application-checks.yml'.freeze
  CHECKS_PATHS = [CHECKS_PATH, "#{CHECKS_PATH}@#{BRANCH}", "#{CHECKS_PATH}@refs/heads/#{BRANCH}"].freeze

  # @param event [Hash] trusted workflow_run webhook payload from GitHub Actions
  # @return [String, nil] the successfully checked canonical master push SHA
  def self.checked_commit(event)
    run = event['workflow_run']
    return unless event['action'] == 'completed' && run &&
      event.dig('repository', 'full_name') == REPOSITORY &&
      run.dig('repository', 'full_name') == REPOSITORY &&
      run.dig('head_repository', 'full_name') == REPOSITORY &&
      run['name'] == 'Application checks' && CHECKS_PATHS.include?(run['path']) &&
      run['event'] == 'push' && run['head_branch'] == BRANCH &&
      run['status'] == 'completed' && run['conclusion'] == 'success'

    sha = run['head_sha']
    sha if sha.is_a?(String) && sha.match?(/\A[a-f0-9]{40}\z/)
  end

  # GitHub reports merge_commit_sha for merge commits, squash commits, and rebase tips.
  # @return [Hash, nil] the associated merged PR whose base was updated to this SHA
  def self.merged_pull_request(sha)
    output, status = Open3.capture2('gh', 'api', '--paginate', '--slurp',
                                    "repos/#{REPOSITORY}/commits/#{sha}/pulls?per_page=100")
    abort "Unable to verify pull request associations for #{sha}." unless status.success?

    pages = JSON.parse(output)
    pages.flatten.find do |pull_request|
      pull_request['state'] == 'closed' &&
        pull_request['merged_at'].is_a?(String) && !pull_request['merged_at'].empty? &&
        pull_request['merge_commit_sha'] == sha &&
        pull_request.dig('base', 'ref') == BRANCH &&
        pull_request.dig('base', 'repo', 'full_name') == REPOSITORY
    end
  end
end

event = JSON.parse(File.read(ENV.fetch('GITHUB_EVENT_PATH')))
sha = ApplicationImageGate.checked_commit(event)
message = if !sha
  'Skipped application image publication because the run was not a successful canonical master push of Application checks.'
elsif ApplicationImageGate.merged_pull_request(sha)
  File.open(ENV.fetch('GITHUB_OUTPUT'), 'a') { |output| output.puts "revision=#{sha}" }
  "Application image publication approved for `#{sha}`."
else
  "Skipped application image publication because GitHub found no pull request merged into canonical master at `#{sha}`."
end
puts message
File.open(ENV.fetch('GITHUB_STEP_SUMMARY'), 'a') { |summary| summary.puts message }
