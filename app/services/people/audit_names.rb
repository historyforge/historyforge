# frozen_string_literal: true

module People
  # Refreshes searchable names and records duplicate display names for review.
  class AuditNames
    def self.call
      Person.includes(:names).find_each { |person| new(person:).call }
    end

    def call
      person.names.each(&:save!)
      return if duplicate_names.empty?

      # Recheck after the lock reloads the Person, and serialize concurrent audit runs.
      person.with_lock do
        duplicate_names.each do |name|
          person.flags.unresolved.find_or_create_by!(
            flagged_by: nil, reason: 'incorrect', message: "Possible duplicate name variant: \"#{name}\"."
          )
        end
      end
    end

    private

    attr_reader :person

    def initialize(person:)
      @person = person
    end

    # @return [Array<String>] Full display names shared by multiple saved rows.
    def duplicate_names
      person.names.map(&:name).tally.select { |_name, count| count > 1 }.keys
    end
  end
end
