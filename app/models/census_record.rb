# frozen_string_literal: true

# Base class for census records.
class CensusRecord < ApplicationRecord
  self.abstract_class = true
  self.ignored_columns += %i[ward_str enum_dist_str]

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
  validates :person_id,
            numericality: { only_integer: true, greater_than: 0, message: 'must be a positive whole number' },
            if: -> { person_id_came_from_user? && person_id_before_type_cast.present? }
  validate :person_id_exists, if: :will_save_change_to_person_id?
  validate :dont_add_same_person, on: :create
  validates :pob, vocabulary: { name: :pob, allow_blank: true }

  after_initialize :set_defaults
  before_save :ensure_housing
  after_save -> { DetailPages::SharedDependencies.census_changed(self) }
  after_destroy -> { DetailPages::SharedDependencies.census_changed(self) }
  after_touch -> { DetailPages::SharedDependencies.census_changed(self) }

  after_commit :add_name_to_person_record, if: :saved_change_to_person_id?
  after_commit :add_locality_to_person_record, if: :saved_change_to_person_id?
  after_commit on: %i[create update], if: :saved_change_to_person_id? do
    People::RefreshCensusEstimates.new(record: self).refresh_connection
  end
  after_commit on: :update, if: :birth_year_evidence_changed? do
    People::RefreshCensusEstimates.new(record: self).refresh_birth_year
  end
  after_destroy_commit do
    People::RefreshCensusEstimates.new(record: self).refresh_after_deletion
  end
  # Generation locks and reloads this row, so callbacks that read saved changes run first.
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

  # @param year [Integer, String] The legacy census year.
  # @return [Class<CensusRecord>] The original federal model for the year.
  # @raise [NameError] If the legacy year has no registered census.
  def self.for_year(year)
    definition = CensusRegistry.for_jurisdiction(CensusRegistry::FEDERAL_JURISDICTION, year)
    raise NameError, "Unknown federal census year: #{year}" unless definition

    definition.model
  end

  # @return [CensusDefinition, nil] The definition for this concrete census model.
  def self.census_definition
    CensusRegistry.for_model(self)
  end

  delegate :census_definition, to: :class

  def self.human_name
    "#{year} Census Record"
  end

  def infant_birth_year
    CensusRecords::BirthYearEvidence.new(record: self).infant_birth_year
  end

  def implied_birth_year
    CensusRecords::BirthYearEvidence.new(record: self).implied_birth_year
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

  # Expires the public detail document. For callback-free writes, call after commit.
  # @return [void]
  def expire_public_detail_page
    definition = census_definition
    CensusRecords::DetailPageCache.expire_record(definition:, id:) if definition
  end

  # @return [ActiveRecord::Relation] Household candidates before visibility checks.
  def fellows
    CensusRecords::FindFamilyMembers.call(record: self)
  end
  memoize :fellows

  def ensure_housing
    return unless building_id.blank? && ensure_building == '1'

    self.building = BuildingFromAddress.new(self).perform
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

  private

  # A blank link is valid. The database foreign key also protects concurrent writes.
  def person_id_exists
    return if person_id.blank? || errors[:person_id].any? || person

    errors.add(:person_id, 'does not identify an existing Person')
  end

  def census_sheet_attributes
    attrs = { locality_id:, ward:, page_number:, page_side: }
    attrs[:enum_dist] = enum_dist if enum_dist_defined?
    attrs
  end

  def birth_year_evidence_changed?
    # The link callback already refreshes both affected people on a reassignment.
    !saved_change_to_person_id? && previous_changes.keys.intersect?(%w[age age_months birth_month birth_year])
  end
end
