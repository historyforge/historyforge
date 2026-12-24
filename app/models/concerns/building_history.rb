# frozen_string_literal: true

module BuildingHistory
  extend ActiveSupport::Concern

  YEAR_RANGE = (1500..2100).freeze
  COLUMNS = %w[parent_id hive_year combined_into_id combined_year].freeze

  included do
    belongs_to :parent, class_name: 'Building', optional: true, inverse_of: :children
    has_many :children, class_name: 'Building', foreign_key: :parent_id, dependent: :nullify, inverse_of: :parent
    belongs_to :combined_into, class_name: 'Building', optional: true, inverse_of: :combined_from
    has_many :combined_from, class_name: 'Building', foreign_key: :combined_into_id, inverse_of: :combined_into

    before_validation :lock_history, if: :history_changed?
    validates :hive_year, :combined_year, numericality: { only_integer: true, allow_nil: true }
    validate :validate_history
    before_destroy :clear_combination_links, prepend: true
  end

  class_methods do
    def lock_history
      connection.execute('SELECT pg_advisory_xact_lock(301, 0)')
    end
  end

  def incoming_history
    links = combined_from.to_a.map { |unit| unit.combination_link(self) }
    links.unshift(split_link(parent)) if parent
    links
  end

  def outgoing_history
    links = children.to_a.map { |unit| unit.split_link(self) }
    links << combination_link(combined_into) if combined_into
    links
  end

  def split_link(earlier)
    Buildings::HistoryLink.new(predecessor: earlier, successor: self, transition_type: 'split', effective_year: hive_year)
  end

  def combination_link(later)
    Buildings::HistoryLink.new(predecessor: self, successor: later, transition_type: 'combination', effective_year: combined_year)
  end

  def history_revision
    Digest::SHA256.hexdigest([parent_id, hive_year, combined_into_id, combined_year, combined_from.order(:id).pluck(:id, :combined_year)].to_json)
  end

  private

  def history_changed?
    COLUMNS.any? { |column| will_save_change_to_attribute?(column) } ||
      (persisted? && will_save_change_to_locality_id?)
  end

  def lock_history
    self.class.lock_history
  end

  def validate_history
    %w[hive_year combined_year].each do |attribute|
      year = self[attribute]
      if will_save_change_to_attribute?(attribute) && year && !YEAR_RANGE.cover?(year)
        errors.add(attribute, "is out of range (#{YEAR_RANGE.begin}–#{YEAR_RANGE.end})")
      end
    end
    validate_history_target(:parent) if will_save_change_to_parent_id?
    validate_history_target(:combined_into) if will_save_change_to_combined_into_id?
    return unless persisted? && will_save_change_to_locality_id?

    related = self.class.where(id: [parent_id, combined_into_id].compact)
                        .or(self.class.where(parent_id: id)).or(self.class.where(combined_into_id: id))
    if related.where('locality_id IS DISTINCT FROM ?', locality_id).exists?
      errors.add(:locality, 'must match the linked buildings')
    end
  end

  def validate_history_target(association)
    target_id = public_send("#{association}_id")
    return unless target_id

    target = self.class.find_by(id: target_id)
    if target_id == id
      errors.add(association, 'must be a different building')
    elsif !target || target.locality_id != locality_id
      errors.add(association, 'must be a building in the same locality')
    elsif id && history_cycle?(association, target_id)
      errors.add(association, 'would create a cycle')
    end
  end

  # Follow one relationship at a time so a unit can combine back into its split parent.
  def history_cycle?(association, target_id)
    column = self.class.connection.quote_column_name("#{association}_id")
    sql = self.class.sanitize_sql_array([<<~SQL, target_id, id])
      WITH RECURSIVE links(id) AS (
        SELECT CAST(? AS bigint)
        UNION
        SELECT buildings.#{column} FROM links JOIN buildings ON buildings.id = links.id
        WHERE buildings.#{column} IS NOT NULL
      )
      SELECT EXISTS (SELECT 1 FROM links WHERE id = ?)
    SQL
    self.class.uncached { self.class.connection.select_value(sql) }
  end

  def clear_combination_links
    lock_history
    DetailPages::SharedDependencies.building_destroying(self)
    combined_from.update_all(combined_into_id: nil, combined_year: nil)
  end
end
