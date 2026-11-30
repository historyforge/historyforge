# frozen_string_literal: true

class BuildingTransition < ApplicationRecord
  TYPES = %w[split combination].freeze
  YEAR_LABELS = {
    'split' => 'First year recorded separately',
    'combination' => 'First year recorded as one dwelling',
  }.freeze

  belongs_to :predecessor, class_name: 'Building', inverse_of: :outgoing_transitions
  belongs_to :successor, class_name: 'Building', inverse_of: :incoming_transitions

  validates :transition_type, inclusion: { in: TYPES }
  validates :effective_year, numericality: { only_integer: true, allow_nil: true }
  validates :predecessor_id, uniqueness: { scope: :successor_id }, if: :successor_id?
  validate :validate_endpoints, if: :endpoints_changed?

  private

  def endpoints_changed?
    new_record? || will_save_change_to_predecessor_id? || will_save_change_to_successor_id?
  end

  def validate_endpoints
    return unless predecessor && successor

    if predecessor == successor
      errors.add(:predecessor, 'must be a different building')
    elsif predecessor.locality_id != successor.locality_id
      errors.add(:predecessor, 'must be in the same locality')
    elsif successor_id && creates_cycle?
      errors.add(:predecessor, 'would create a cycle')
    end
  end

  def creates_cycle?
    # Serialize graph additions so concurrent saves cannot each create half of a cycle.
    self.class.connection.execute('SELECT pg_advisory_xact_lock(301, 0)')
    sql = self.class.sanitize_sql_array([<<~SQL, successor_id, id, predecessor_id])
      WITH RECURSIVE reachable(building_id) AS (
        SELECT CAST(? AS bigint)
        UNION
        SELECT links.successor_id
        FROM reachable JOIN building_transitions links ON links.predecessor_id = reachable.building_id
        WHERE links.id IS DISTINCT FROM CAST(? AS bigint)
      )
      SELECT EXISTS (SELECT 1 FROM reachable WHERE building_id = ?)
    SQL
    self.class.uncached { self.class.connection.select_value(sql) }
  end
end
