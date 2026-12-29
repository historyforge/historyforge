require 'active_support/core_ext/integer/time'

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Store uploaded files on the local file system (see config/storage.yml for options).
  config.active_storage.service = :local

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  # config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  # config.force_ssl = true

  # Skip http-to-https redirect for the default health check endpoint.
  # config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch('RAILS_LOG_LEVEL', 'info')

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Web and maintenance processes share the installation's mounted cache directory.
  config.cache_store = :file_store, ENV['HF_RAILS_CACHE_DIR'].presence || Rails.root.join('storage/rails-cache')

  # Only public detail HTML uses this optional, single-host database. Keep it
  # separate from the primary PostgreSQL connection and the FileStore cleanup.
  if ENV.key?('HF_SOLID_CACHE_DIR')
    directory = Pathname.new(ENV.fetch('HF_SOLID_CACHE_DIR'))
    unless directory.absolute? && directory.directory? && directory.writable?
      raise 'HF_SOLID_CACHE_DIR must be an existing writable absolute directory on persistent local storage'
    end

    file_store = Pathname.new(config.cache_store.last).expand_path
    file_store = file_store.realpath if file_store.exist?
    if directory.realpath.ascend.include?(file_store)
      raise 'HF_SOLID_CACHE_DIR must be outside Rails FileStore to avoid cleanup scanning the SQLite database'
    end

    config.solid_cache.connects_to = {
      database: { writing: {
        adapter: 'sqlite3', database: directory.join('detail-pages-v1.sqlite3').to_s,
        pool: Integer(ENV.fetch('RAILS_MAX_THREADS', 5)) + 1, timeout: 1000
      } }
    }
    config.after_initialize do |app|
      app.config.x.detail_pages.html_store = DetailPages::SolidStore.build(directory)
    end
  end

  # Replace the default in-process and non-durable queuing backend for Active Job.
  # config.active_job.queue_adapter = :resque

  # Ignore bad email addresses and do not raise email delivery errors.
  # Set this to true and configure the email server for immediate delivery to raise delivery errors.
  # config.action_mailer.raise_delivery_errors = false

  # Mail delivery and URLs are configured in initializers/historyforge_mailer.rb.

  # Specify outgoing SMTP server. Remember to add smtp/* credentials via bin/rails credentials:edit.
  # config.action_mailer.smtp_settings = {
  #   user_name: Rails.application.credentials.dig(:smtp, :user_name),
  #   password: Rails.application.credentials.dig(:smtp, :password),
  #   address: "smtp.example.com",
  #   port: 587,
  #   authentication: :plain
  # }

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Enable DNS rebinding protection and other `Host` header attacks.
  # config.hosts = [
  #   "example.com",     # Allow requests from example.com
  #   /.*\.example\.com/ # Allow requests from subdomains like `www.example.com`
  # ]
  #
  # Skip DNS rebinding protection for the default health check endpoint.
  # config.host_authorization = { exclude: ->(request) { request.path == "/up" } }

  # HistoryForge configuration — preserve when running rails app:update.
  config.assets.compile = false
  config.active_job.queue_name_prefix = 'historyforge_production'
  config.active_job.queue_adapter = :inline
  config.action_mailer.perform_caching = false
  config.action_mailer.raise_delivery_errors = true
  config.log_formatter = Logger::Formatter.new
  config.logger = ActiveSupport::Logger.new($stdout)
    .tap { |logger| logger.formatter = Logger::Formatter.new }
    .then { |logger| ActiveSupport::TaggedLogging.new(logger) }
  config.force_ssl = true
  config.ssl_options = { redirect: { exclude: ->(request) { request.path == '/check.txt' } } }
  config.silence_healthcheck_path = '/check.txt'
  config.public_file_server.enabled = true
  # Public files also include undigested icons and error pages.
  config.public_file_server.headers = {}
end
