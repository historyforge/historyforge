# == Schema Information
#
# Table name: bulk_updates
#
#  id              :integer          not null, primary key
#  year            :integer
#  field           :string
#  value_from      :string
#  value_to        :string
#  user_id         :integer          not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  search_criteria :jsonb
#  jurisdiction    :string           default("us"), not null
#
# Indexes
#
#  index_bulk_updates_on_jurisdiction_and_year  (jurisdiction,year)
#  index_bulk_updates_on_user_id               (user_id)
#

# frozen_string_literal: true

class BulkUpdate < ApplicationRecord
  belongs_to :user
  has_many :records, class_name: 'BulkUpdatedRecord', dependent: :destroy, inverse_of: :bulk_update
  has_many :census_records, through: :records, source: :record, inverse_of: :bulk_updates

  validates :field, presence: true

  # @param definition [CensusDefinition] The exact census whose bulk updates may be read or created.
  scope :for_census, ->(definition) { where(jurisdiction: definition.jurisdiction, year: definition.year) }

  def self.search_verifier
    Rails.application.message_verifier('census-bulk-update-search')
  end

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

  def targets(creator_scope: nil)
    return resource_class.none if value_from.blank?

    matches = resource_class.where(field => value_from)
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

  private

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
