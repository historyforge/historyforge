# frozen_string_literal: true

class Current < ActiveSupport::CurrentAttributes
  attribute :locality_id, :locality
  attribute :settings
end
