# frozen_string_literal: true

module People
  # Refreshes searchable names and records duplicate first-and-last-name pairs for review.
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

    # @return [Array<String>] First and last names shared by multiple saved rows.
    def duplicate_names
      person.names.group_by { |name| [name.first_name, name.last_name] }.filter_map do |parts, names|
        parts.join(' ') if names.size > 1
      end
    end
  end
end
