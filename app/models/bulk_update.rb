# == Schema Information
#
# Table name: bulk_updates
#
#  id              :bigint           not null, primary key
#  year            :integer
#  field           :string
#  value_from      :string
#  value_to        :string
#  user_id         :bigint           not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  search_criteria :jsonb
#  jurisdiction    :string           default("us"), not null
#
# Indexes
#
#  index_bulk_updates_on_jurisdiction_and_year  (jurisdiction,year)
#  index_bulk_updates_on_user_id                (user_id)
#

# frozen_string_literal: true

# Stores a census bulk edit, its candidate filters, and its audit links.
class BulkUpdate < ApplicationRecord
  belongs_to :user
  has_many :records, class_name: 'BulkUpdatedRecord', dependent: :destroy, inverse_of: :bulk_update
  has_many :census_records, through: :records, source: :record, inverse_of: :bulk_updates

  validates :field, inclusion: { in: :editable_fields }

  # @param definition [CensusDefinition] The exact census whose bulk updates may be read or created.
  scope :for_census, ->(definition) { where(jurisdiction: definition.jurisdiction, year: definition.year) }

  # @return [ActiveSupport::MessageVerifier] verifier for user- and year-bound candidate filters
  def self.search_verifier
    Rails.application.message_verifier('census-bulk-update-search')
  end

  # Saves each replacement and its audit link in a single transaction.
  # @param records_to_update [Enumerable, nil] confirmed records, or nil to resolve targets
  def perform(records_to_update = nil)
    self.class.transaction(requires_new: true) do
      (records_to_update || targets).each do |record|
        record[field] = value_to
        record.comment = comment
        record.save!
        records.create! record: record
      end
    end
  end

  # Finds exact source values within the saved filters. A blank source matches
  # NULL and, for text columns, the empty string. An empty draft has no targets.
  # @param creator_scope [Symbol, Integer, nil] :all for unrestricted creator filtering, a user ID for self-only
  #   filtering, or nil when creator filtering is unauthorized
  # @return [ActiveRecord::Relation] matching census rows, suitable for row locking
  def targets(creator_scope: nil)
    return resource_class.none if value_from.blank? && value_to.blank?

    matches = resource_class.where(field => source_values)
    return matches unless search_criteria

    # Keep the outer relation on the census table so confirmation can lock its rows.
    matches.where(id: candidate_ids(creator_scope))
  end

  def comment
    @comment ||= "Bulk Update of #{field} from \"#{value_from}\" to \"#{value_to}\"."
  end

  # @return [CensusDefinition, nil] The registered schedule identified by the stored jurisdiction and year.
  def census_definition
    CensusRegistry.for_jurisdiction(jurisdiction, year)
  end

  def resource_class
    census_definition&.model
  end

  # @return [Array<String>] persisted Census fields available on this schedule's transcription form
  def editable_fields
    definition = census_definition
    return [] unless definition

    definition.form_fields.editable_fields.map(&:to_s) & definition.model.column_names
  end

  private

  def source_values
    return value_from if value_from.present?

    %i[string text].include?(resource_class.type_for_attribute(field).type) ? [nil, ''] : nil
  end

  def candidate_ids(creator_scope)
    criteria = search_criteria.with_indifferent_access
    if creator_scope.nil? && criteria[:s].to_h.keys.intersect?(CreatorFilter::PARAM_KEYS.map(&:to_s))
      return resource_class.none.select(:id)
    end

    Current.set(locality_id: criteria[:locality_id]) do
      search = CensusRecordSearch.generate(definition: census_definition, params: criteria, user:, creator_scope:)
      search.scoped.except(:order, :includes).select(:id)
    end
  end
end
