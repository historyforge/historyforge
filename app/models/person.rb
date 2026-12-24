# == Schema Information
#
# Table name: people
#
#  id                      :integer          not null, primary key
#  created_at              :datetime         not null
#  updated_at              :datetime         not null
#  last_name               :string
#  first_name              :string
#  middle_name             :string
#  sex                     :string(12)
#  race                    :string
#  ever_enslaved           :boolean          default(False)
#  name_prefix             :string
#  name_suffix             :string
#  searchable_name         :text
#  birth_year              :integer
#  is_birth_year_estimated :boolean          default(TRUE)
#  pob                     :string
#  is_pob_estimated        :boolean          default(TRUE)
#  notes                   :text
#  description             :text
#  sortable_name           :string
#  death_year              :integer
#  is_death_year_estimated :boolean          default(FALSE)
#
#
# Indexes
#
#  people_name_trgm  (searchable_name) USING gist
#

# frozen_string_literal: true

# A person record is the glue that connects multiple census records to the same individual person. A person record
# itself is pretty sparse, mainly glue, but does not have to have census records.
class Person < ApplicationRecord
  include RaceWriteInFilter
  include Flaggable
  include PersonNames
  include Versioning

  belongs_to :created_by, class_name: 'User', optional: true

  NAME_VARIANT_ATTRIBUTES = %w[first_name last_name].freeze
  PRIMARY_NAME_ATTRIBUTES = %w[name_prefix first_name middle_name last_name name_suffix].freeze
  SEXES = %w[M F].freeze
  RACES = %w[W B Mu Mex In Ch Jp Fil Hin Kor AsiInd].freeze

  define_enumeration :sex, SEXES
  define_enumeration :race, RACES
  enable_race_write_in_filter

  # The dependent associations clear Census links with bulk SQL.
  after_destroy -> { CensusRecords::DetailPageDependencies.expire_all_after_commit }
  before_destroy -> { DetailPages::SharedDependencies.person_destroying(self) }, prepend: true

  has_many :census1850_records, dependent: :nullify, class_name: 'Census1850Record', inverse_of: :person
  has_many :census1860_records, dependent: :nullify, class_name: 'Census1860Record', inverse_of: :person
  has_many :census1870_records, dependent: :nullify, class_name: 'Census1870Record', inverse_of: :person
  has_many :census1880_records, dependent: :nullify, class_name: 'Census1880Record', inverse_of: :person
  has_many :census1900_records, dependent: :nullify, class_name: 'Census1900Record', inverse_of: :person
  has_many :census1910_records, dependent: :nullify, class_name: 'Census1910Record', inverse_of: :person
  has_many :census1920_records, dependent: :nullify, class_name: 'Census1920Record', inverse_of: :person
  has_many :census1930_records, dependent: :nullify, class_name: 'Census1930Record', inverse_of: :person
  has_many :census1940_records, dependent: :nullify, class_name: 'Census1940Record', inverse_of: :person
  has_many :census1950_records, dependent: :nullify, class_name: 'Census1950Record', inverse_of: :person
  after_save -> { People::DetailPageDependencies.person_changed(self) }
  after_update -> { Buildings::DetailPageDependencies.person_changed(self) }

  expire_media_link = ->(person, _asset) { People::DetailPageDependencies.expire_people(person.id) }
  has_and_belongs_to_many :photos, class_name: 'Photograph', dependent: :nullify,
                          after_add: expire_media_link, after_remove: expire_media_link
  has_and_belongs_to_many :audios, dependent: :nullify, after_add: expire_media_link, after_remove: expire_media_link
  has_and_belongs_to_many :videos, dependent: :nullify, after_add: expire_media_link, after_remove: expire_media_link
  expire_narrative_link = lambda do |person, narrative|
    People::DetailPageDependencies.expire_people(person.id)
    Buildings::DetailPageDependencies.associated_record_changed(narrative)
  end
  has_and_belongs_to_many :narratives, dependent: :nullify,
                          after_add: expire_narrative_link, after_remove: expire_narrative_link
  has_and_belongs_to_many :localities
  has_many :names, -> { order('last_name asc, first_name asc') },
           class_name: 'PersonName',
           dependent: :destroy,
           autosave: true,
           inverse_of: :person
  accepts_nested_attributes_for :names, allow_destroy: true, reject_if: proc { |p| p['first_name'].blank? || p['last_name'].blank? }

  validates :first_name, :last_name, :sex, presence: true
  validates :race, presence: true, on: :census_generation

  before_validation do
    self.sex = nil if sex.blank? || sex == 'on'
    self.race = nil if race.blank? || race == 'on'
  end

  before_save :ensure_primary_name
  before_create do
    creator = PaperTrail.request.whodunnit.to_s
    self.created_by_id ||= creator.to_i if creator.match?(/\A[1-9][0-9]{0,9}\z/)
  end

  scope :fuzzy_name_search, lambda { |names|
    names = names.is_a?(String) ? names.downcase.split : names
    where(id: PersonName.select(:person_id)
                        .where(names.map { 'person_names.searchable_name % ?' }.join(' AND '), *names)
                        .where('person_names.person_id=people.id'))
  }

  scope :uncensused, lambda {
    qry = self
    CensusYears.each { |year| qry = qry.left_outer_joins(:"census#{year}_records") }
    qry.where CensusYears.map { |year| "#{CensusRecord.for_year(year).table_name}.id IS NULL" }.join(' AND ')
  }

  scope :with_census_records, lambda {
    qry = self
    CensusYears.each { |year| qry = qry.includes(:"census#{year}_records") }
    qry
  }

  scope :with_multiple_names, lambda {
    all
      .joins(:names)
      .group('people.id, person_names.last_name')
      .having('COUNT(person_names.last_name) > 1')
  }

  scope :photographed, lambda {
    joins('INNER JOIN people_photographs ON people_photographs.person_id=people.id')
  }

  scope :name_fuzzy_matches, lambda { |names|
    possible_names = names.squish.split.map { |name| People::Nicknames.matches_for(name) }
    query = joins(:names).group('people.id')
    possible_names.each do |name_set|
      if name_set.length == 1
        prefix = "#{sanitize_sql_like(name_set.first.downcase)}%"
        query = query.where('person_names.last_name ILIKE ? OR person_names.first_name ILIKE ?', prefix, prefix)
      else
        conditions = name_set.map { 'person_names.first_name ILIKE ?' }.join(' OR ')
        exact_aliases = name_set.map { |name| sanitize_sql_like(name.downcase) }
        query = query.where(conditions, *exact_aliases)
      end
    end
    query
  }

  scope :autocomplete_name_matches, lambda { |names|
    tokens = names.squish.split
    next name_fuzzy_matches(names) unless tokens.size == 2

    first, second = tokens
    first_prefix, second_prefix = tokens.map { |token| "#{sanitize_sql_like(token)}%" }
    first_aliases = People::Nicknames.matches_for(first.downcase).map { |name| sanitize_sql_like(name) }
    second_aliases = People::Nicknames.matches_for(second.downcase).map { |name| sanitize_sql_like(name) }
    first_given_names = [first_prefix, *first_aliases]
    second_given_names = [second_prefix, *second_aliases]

    joins(:names).group('people.id').where(<<~SQL, first_prefix:, second_prefix:, first_given_names:, second_given_names:)
      (person_names.first_name ILIKE ANY (ARRAY[:first_given_names]) AND person_names.last_name ILIKE :second_prefix)
      OR (person_names.first_name ILIKE ANY (ARRAY[:second_given_names]) AND person_names.last_name ILIKE :first_prefix)
    SQL
  }

  def self.ransackable_attributes(_auth_object = nil)
    (super - %w[created_by_id]) + %w[name race_with_write_ins]
  end

  def self.ransackable_scopes(_auth_object = nil)
    super + %w[name_fuzzy_matches]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[names localities census_1850_records census_1860_records
       census_1870_records census_1880_records census_1900_records census_1910_records census_1920_records
       census_1930_records census_1940_records census_1950_records photos]
  end

  def race_label
    return if race.blank? || race == 'on'

    known_values = RACES.map(&:downcase) + NON_WRITE_IN_RACE_VALUES
    return Translator.option(:race, race.strip) if known_values.include?(race.strip.downcase)

    "Other-#{race}"
  end

  # @return [Array<PersonName>] Names in the association apart from the Person's current name.
  def variant_names
    primary_name = names.detect { |name| name.exact_same_name_as?(self) }
    names - [primary_name]
  end

  # To make the "Mark n Reviewed" button not show up because there is not a person review system at the moment
  def reviewed?
    true
  end

  # We want to have a "name variant" record with the person's full name in it
  # because we use the name variant index for fuzzy name searches. We want someone
  # to be able to search for "Robert H Treman" and have a hope of finding something.
  # @param record [CensusRecord] The appearance providing the recorded name.
  # @return [PersonName, nil] An unsaved name, or nil if the full name is already present.
  def add_name_from(record)
    return if names.any? { |name| name.exact_same_name_as?(record) }

    names.build(
      first_name: record.first_name,
      last_name: record.last_name,
      middle_name: record.middle_name,
      name_prefix: record.name_prefix,
      name_suffix: record.name_suffix,
      is_primary: names.none?(&:is_primary?),
    )
  end

  def add_name_from!(record)
    new_name = add_name_from(record)
    new_name&.save
  end

  def add_locality_from(record)
    return if record.locality.blank?
    return if localities.include?(record.locality)

    localities << record.locality
  end

  def possible_unmatched_records
    return unless first_name.present? && last_name.present?

    CensusYears.sum do |year|
      CensusRecord.for_year(year).where(person_id: nil, sex:, last_name:, first_name:)
    end
  end

  memoize :possible_unmatched_records

  # Checks the five-year tolerance only when both ages can be compared.
  # @param year [Integer] The census year.
  # @param age [Integer, nil] Age implied by the census birth evidence, or nil when unavailable.
  # @return [Boolean] Whether this person remains a candidate after applying any available age evidence.
  def similar_in_age?(year, age)
    return true if birth_year.blank? || age.nil?

    (age_in_year(year) - age).abs <= 5
  end

  def age_in_year(year)
    return year - birth_year if birth_year

    match = census_records.first
    if match
      return 'Un.' if match.age == 999

      diff = match.year - year
      (match.age || 0) - diff
    else
      -1
    end
  end

  # @return [Array<CensusRecord>] Appearances in census-year order using the year associations.
  def census_records
    CensusYears.map { |year| public_send("census#{year}_records").to_a }.flatten(1)
  end

  def relation_to_head
    census_records.select { |record| record.year >= 1880 }.map(&:relation_to_head).uniq.join(', ')
  end

  def occupation
    census_records.map(&:occupation).uniq.join(', ')
  end

  def address
    census_records.map(&:street_address).compact_blank.uniq.join(', ')
  end

  def years
    if birth_year && death_year
      "Lived #{birth_year}-#{death_year}"
    else
      "Born #{birth_year}"
    end
  end

  def estimated_birth_year
    return birth_year unless is_birth_year_estimated?

    People::CensusEstimates.birth_year(records: census_records)
  end

  def unattached?
    census_records.blank? && photos.blank?
  end

  # Adds a missing name entry and keeps an existing primary name selected.
  def ensure_primary_name
    return if first_name.blank? || last_name.blank?

    remaining_names = names.reject(&:marked_for_destruction?)
    return if remaining_names.any? { |name| name.exact_same_name_as?(self) }

    names.build(attributes.slice(*PRIMARY_NAME_ATTRIBUTES).merge(is_primary: remaining_names.none?(&:is_primary?)))
  end
end
