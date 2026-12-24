# == Schema Information
#
# Table name: addresses
#
#  id           :bigint           not null, primary key
#  building_id  :bigint           not null
#  is_primary   :boolean          default(FALSE)
#  house_number :string
#  prefix       :string
#  name         :string
#  suffix       :string
#  city         :string
#  postal_code  :string
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  year         :integer
#
# Indexes
#
#  index_addresses_on_building_id  (building_id)
#

# frozen_string_literal: true

class Address < ApplicationRecord
  belongs_to :building

  after_save -> { People::DetailPageDependencies.expire_all }
  after_save -> { Buildings::DetailPageDependencies.expire_all }
  after_destroy -> { People::DetailPageDependencies.expire_all }
  after_destroy -> { Buildings::DetailPageDependencies.expire_all }
  after_create -> { CensusRecords::DetailPageDependencies.expire_linked(:building_id, [building_id]) }
  after_destroy -> { CensusRecords::DetailPageDependencies.expire_linked(:building_id, [building_id_in_database]) }
  after_update do
    if saved_changes.keys.intersect?(%w[building_id house_number prefix name suffix city])
      CensusRecords::DetailPageDependencies.expire_linked(:building_id, [building_id_before_last_save, building_id])
    end
  end

  alias_attribute :street_name, :name
  alias_attribute :street_prefix, :prefix
  alias_attribute :street_suffix, :suffix

  validates :year, numericality: { minimum: 1500, maximum: 2100, allow_nil: true }

  ransacker :street_address, formatter: proc { |v| v.downcase } do |parent|
    Arel::Nodes::NamedFunction.new('LOWER',
                                   [Arel::Nodes::NamedFunction.new('concat_ws',
                                                                   [Arel::Nodes::Quoted.new(' '),
                                                                    parent.table[:house_number],
                                                                    parent.table[:prefix],
                                                                    parent.table[:name],
                                                                    parent.table[:suffix]
                                                                   ])])
  end

  def self.ransackable_associations(_auth_object = nil)
    ['building']
  end

  def self.ransackable_attributes(_auth_object = nil)
    super + %w[street_address]
  end

  # Newest effective year first, then persisted ID as in the public building API.
  # Undated addresses follow dated ones. New form rows have no ID yet.
  def <=>(other)
    by_year = (other.year || 0) <=> (year || 0)
    by_year.nonzero? || ((id || Float::INFINITY) <=> (other.id || Float::INFINITY))
  end

  def address(place: city)
    [house_number, prefix, name, suffix, place].join(' ')
  end

  def address_with_locality
    address(place: building.locality&.name).squish
  end

  def address_with_year
    year? ? "#{address} (as of #{year})" : address
  end

  def equals?(address)
    house_number == address.house_number && prefix == address.prefix && name == address.name && suffix == address.suffix
  end

  def self.from(item)
    if item.kind_of?(Building)
      item.addresses.find_or_create_by(
        house_number: item.read_attribute(:address_house_number),
        prefix: item.read_attribute(:address_street_prefix),
        name: item.read_attribute(:address_street_name),
        suffix: item.read_attribute(:address_street_suffix),
        city: item.read_attribute(:city),
        year: item.read_attribute(:address_year_earliest),
        is_primary: true
      )
    elsif item.kind_of?(CensusRecord)
      return if item.building_id.blank?

      item.building.addresses.find_or_create_by(
        house_number: item.read_attribute(:street_house_number),
        prefix: item.read_attribute(:street_prefix),
        name: item.read_attribute(:street_name),
        suffix: item.read_attribute(:street_suffix),
        city: item.read_attribute(:city),
        year: item.read_attribute(:year_earliest)
      )
    end
  end
end
