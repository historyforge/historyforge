# frozen_string_literal: true

# Labels and linked records for media views.
class MediaDisplay
  attr_reader :title, :date

  # @param records [Enumerable<Building>] Buildings already scoped by the caller.
  # @return [Array<Building>] Primary street order with numeric house numbers.
  def self.buildings(records)
    records.sort_by do |building|
      address = building.address
      [address.name.to_s, address.prefix.to_s, address.suffix.to_s, address.house_number.to_i, building.id]
    end
  end

  # @param records [Enumerable<Person>] People already scoped by the caller.
  # @return [Array<Person>] Surname order, including a stable tie-breaker for namesakes.
  def self.people(records)
    records.sort_by { |person| [person.last_name, person.first_name, person.middle_name.to_s, person.id] }
  end

  # @param asset [Audio, Video, Photograph] The readable media record.
  def initialize(asset)
    @title = asset.title || 'Untitled'
    @date = asset.date_text || ('No date' if asset.is_a?(Photograph))
  end
end
