# frozen_string_literal: true

module CensusRecords
  class AuditPersonConnection
    def self.call(person:, record:, connected:)
      action = connected ? 'Connected to' : 'Disconnected from'
      person.audit_logs.create(message: "#{action} #{record.year} Census Record for #{record.name}")
    end
  end
end
