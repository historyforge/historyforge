# frozen_string_literal: true

# Base class for census records.
class CensusRecord < ApplicationRecord
  self.abstract_class = true
  self.ignored_columns += %i[ward_str enum_dist_str]

  include CensusRecords::Searchable
  include RaceWriteInFilter
  include CensusRecords::Addressable
  include Moderation
  include PersonNames
  include Flaggable
  include Versioning

  belongs_to :building, optional: true
  belongs_to :person, optional: true
  has_many :bulk_updated_records, as: :record, dependent: :destroy, inverse_of: :record
  has_many :bulk_updates, through: :bulk_updated_records, inverse_of: :records

  attr_accessor :ensure_building

  validates :first_name, :last_name, :family_id, :occupation,
            :page_number, :line_number, :county, :state,
            presence: true
  validates :page_side, presence: true, if: :page_side?
  validates :age, numericality: { greater_than_or_equal_to: -1, allow_nil: true }
  validate :dont_add_same_person, on: :create
  validates :pob, vocabulary: { name: :pob, allow_blank: true }

  after_initialize :set_defaults
  before_save :ensure_housing
  after_commit :add_name_to_person_record, if: :saved_change_to_person_id?
  after_commit :add_locality_to_person_record, if: :saved_change_to_person_id?
  after_commit :audit_person_connection, on: %i[create update], if: :saved_change_to_person_id?
  after_commit :refresh_person_birth_year, on: %i[update destroy], if: :birth_year_evidence_changed?
  after_commit :auto_generate_person_record, if: :saved_change_to_reviewed_at?

  define_enumeration :page_side, %w[A B].freeze, strict: true, if: :page_side?
  define_enumeration :street_prefix, STREET_PREFIXES
  define_enumeration :street_suffix, STREET_SUFFIXES
  define_enumeration :sex, %w[M F].freeze
  define_enumeration :race, %w[W B M].freeze
  define_enumeration :marital_status, %w[S M Wd D].freeze
  define_enumeration :naturalized_alien, %w[Na Pa Al].freeze
  define_enumeration :employment, %w[W Emp OA].freeze
  define_enumeration :owned_or_rented, %w[O R Neither].freeze
  define_enumeration :mortgage, %w[M F].freeze
  define_enumeration :farm_or_house, %w[F H].freeze
  define_enumeration :civil_war_vet, %w[UA UN CA CN].freeze

  scope :unhoused, -> { where(building_id: nil) }
  scope :unmatched, -> { where(person_id: nil) }

  scope :name_cont, lambda { |name|
    query = name.downcase
    fuzzy_name_search(query).or(where('searchable_name %> ?', query))
  }

  ransacker :name do |parent|
    parent.table[:searchable_name]
  end

  ransacker :city, formatter: lambda(&:downcase) do |parent|
    Arel::Nodes::NamedFunction.new('LOWER', [parent.table[:city]])
  end

  class_attribute :income_amount_fields, default: [].freeze

  def self.search_income_amounts(*fields)
    self.income_amount_fields = fields.freeze

    fields.each do |field|
      ransacker :"#{field}_amount", type: :decimal do |parent|
        column = parent.table[field]
        amount = Arel::Nodes::NamedFunction.new('CAST', [column.as('numeric')])
        Arel::Nodes::Case.new.when(column.matches_regexp('^[+-]?[0-9]+$')).then(amount)
      end
    end
  end

  def self.ransackable_attributes(_auth_object = nil)
    attributes = (super - %w[created_by_id]) + %w[name street_address] + income_amount_fields.map { |field| "#{field}_amount" }
    attributes << 'race_with_write_ins' if race_write_in_filter
    attributes
  end

  def self.ransackable_scopes(_auth_object = nil)
    super + %w[name_cont]
  end

  class_attribute :year

  def self.for_year(year)
    "Census#{year}Record".constantize
  end

  def self.human_name
    "#{year} Census Record"
  end

  def infant_birth_year
    return unless age.nil? || age.zero?

    birth_year_from_infant_fields
  end

  def implied_birth_year
    # The integer column can cast malformed input on an unsaved record to zero.
    years_old = Integer(age_before_type_cast.to_s, 10, exception: false)
    return year - years_old if years_old&.between?(1, 120)
    return infant_birth_year || year if years_old == 0

    # The 1900 schedule records a birth year separately from the age.
    recorded_year = self[:birth_year] if has_attribute?(:birth_year)
    return recorded_year if recorded_year&.between?(year - 120, year)

    # The 1900 schedule recorded birth months for people of all ages.
    return if year == 1900 && !age_months&.between?(0, 12)

    birth_year_from_infant_fields
  end

  private def birth_year_from_infant_fields
    recorded_year = self[:birth_year] if has_attribute?(:birth_year)
    return recorded_year if recorded_year&.between?(year - 1, year)

    census_month, census_day = case year
                              when 1850, 1860, 1870, 1880, 1900 then [6, 1]
                              when 1910 then [4, 15]
                              when 1920 then [1, 1]
                              when 1930, 1940, 1950 then [4, 1]
                              else return
                              end
    month = self[:birth_month] if has_attribute?(:birth_month)
    months_old = self[:age_months] if has_attribute?(:age_months)

    # A birth in the census month could be in either year. Prefer the recorded age in months in that case.
    return month < census_month ? year : year - 1 if month&.between?(1, 12) && month != census_month
    return (Date.new(year, census_month, census_day) << months_old).year if months_old&.between?(0, 12)

    year - 1 if month == census_month
  end

  def per_side
    50
  end

  def per_page
    100
  end

  def page_side?
    true
  end

  def page_side_optional?
    false
  end

  def field_for(field)
    respond_to?(field) ? public_send(field) : '?'
  end

  def set_defaults
    CensusRecords::SetDefaults.call(record: self)
  end

  def dont_add_same_person
    if duplicate_census_scope?
      errors.add :base, 'A record already exists for this census sheet, side, and line number.'
    elsif likely_matches?
      errors.add :base, 'A person with the same name and age already exists in this census household on this sheet.'
    end
  end

  scope :not_me, ->(record) { record.persisted? ? where.not(id: record.id) : self }
  def duplicate_census_scope?
    self.class.where(census_sheet_attributes.merge(line_number:))
      .not_me(self)
      .exists?
  end

  def enum_dist_defined?
    return @enum_dist_defined if defined?(@enum_dist_defined)

    @enum_dist_defined = self.class.columns.detect { |c| c.name == 'enum_dist' }
  end

  def likely_matches?
    return false unless locality_id && page_number && family_id.present? && first_name.present? && last_name.present?

    attrs = { family_id:, dwelling_number:, first_name:, middle_name:, last_name:, name_prefix:, name_suffix:, age: }
    attrs[:post_office] = post_office if has_attribute?(:post_office)
    attrs[:age_months] = age_months if has_attribute?(:age_months)
    return false if age.nil? && attrs[:age_months].nil?

    self.class.where(census_sheet_attributes).where(attrs)
      .not_me(self)
      .exists?
  end

  private def census_sheet_attributes
    attrs = { locality_id:, ward:, page_number:, page_side: }
    attrs[:enum_dist] = enum_dist if enum_dist_defined?
    attrs
  end

  # @return [Array<People::LikelyMatches::Suggestion>]
  def person_match_suggestions
    People::LikelyMatches.call(record: self)
  end
  memoize :person_match_suggestions

  def fellows
    CensusRecords::FindFamilyMembers.call(record: self)
  end
  memoize :fellows

  def ensure_housing
    return unless building_id.blank? && ensure_building == '1'

    self.building = BuildingFromAddress.new(self).perform
  end

  def audit_person_connection
    person_from_id, person_to_id = saved_change_to_person_id
    # A merge may delete the former Person before this after-commit callback runs.
    person_from = Person.find_by(id: person_from_id) if person_from_id.present?
    person_to = Person.find_by(id: person_to_id) if person_to_id.present?
    CensusRecords::AuditPersonConnection.call(person_from:, person_to:, year:, name:)
  end

  private def birth_year_evidence_changed?
    return true if destroyed?

    # The link callback already refreshes both affected people on a reassignment.
    !saved_change_to_person_id? && previous_changes.keys.intersect?(%w[age age_months birth_month birth_year])
  end

  private def refresh_person_birth_year
    linked_person = Person.find_by(id: person_id) if person_id
    return unless linked_person&.is_birth_year_estimated?

    linked_person.estimate_birth_year
    linked_person.save if linked_person.will_save_change_to_birth_year?
  end

  def add_name_to_person_record
    person&.add_name_from!(self)
  end

  def add_locality_to_person_record
    person&.add_locality_from(self)
  end

  def auto_generate_person_record
    return unless reviewed? && person_id.blank? && CensusRecords::OnlyOneCensusYear.call

    People::GenerateFromCensusRecord.call(record: self)
  end
end
