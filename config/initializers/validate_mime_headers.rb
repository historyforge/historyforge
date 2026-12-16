# frozen_string_literal: true

require Rails.root.join('lib/middleware/validate_mime_headers')

Rails.application.config.middleware.insert_after IndexingPolicy, ValidateMimeHeaders
