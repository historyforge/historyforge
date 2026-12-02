# frozen_string_literal: true

module BuildingHistory
  extend ActiveSupport::Concern

  HISTORY_COLUMNS = %w[parent_id hive_year combined_into_id combined_year].freeze

  included do
    belongs_to :parent, class_name: 'Building', optional: true, inverse_of: :children
    has_many :children, class_name: 'Building', foreign_key: :parent_id, dependent: :nullify, inverse_of: :parent
    belongs_to :combined_into, class_name: 'Building', optional: true, inverse_of: :combined_from
    has_many :combined_from, class_name: 'Building', foreign_key: :combined_into_id, inverse_of: :combined_into

    before_validation :lock_history, if: :history_changed?
    validates :hive_year, :combined_year, numericality: { only_integer: true, allow_nil: true }
    validate :validate_history_year_range
    validate :validate_history_endpoints, if: :history_changed?
    validate :validate_history_locality, if: :will_save_change_to_locality_id?
    validate :validate_predecessor_groups, if: -> { @predecessor_groups }
    after_save :save_combining_buildings, if: -> { @predecessor_groups }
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

  def predecessor_groups
    return @predecessor_groups if @predecessor_groups

    incoming_history.group_by { |link| [link.transition_type, link.effective_year] }.map do |(transition_type, effective_year), links|
      Buildings::PredecessorGroup.new(transition_type:, effective_year:, predecessor_ids: links.map(&:predecessor_id))
    end
  end

  def predecessor_revision
    values = [parent_id, hive_year, combined_from.order(:id).pluck(:id, :combined_year)]
    Digest::SHA256.hexdigest(values.to_json)
  end

  def predecessor_groups_attributes=(attributes)
    @predecessor_groups = Buildings::PredecessorGroup.from_attributes(attributes).reject { |group| group.predecessor_ids.empty? }
    split = @predecessor_groups.find { |group| group.transition_type == 'split' }
    if split || parent_id
      self.parent_id = split&.predecessor_ids&.first
      self.hive_year = split&.effective_year
    end
  end

  private

  def history_changed?
    @predecessor_groups || (persisted? && will_save_change_to_locality_id?) ||
      will_save_change_to_parent_id? || will_save_change_to_combined_into_id?
  end

  def lock_history
    self.class.lock_history
  end

  def validate_history_year_range
    %w[hive_year combined_year].each do |attribute|
      errors.add(attribute, 'is out of range') unless self.class.type_for_attribute(attribute).serializable?(self[attribute])
    end
  end

  def validate_history_endpoints
    validate_history_target(:parent) if will_save_change_to_parent_id?
    validate_history_target(:combined_into) if will_save_change_to_combined_into_id?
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

  # Only follow links of the same kind. A unit may combine back into its split parent.
  def history_cycle?(association, target_id, origin_id = id)
    column = self.class.connection.quote_column_name("#{association}_id")
    sql = self.class.sanitize_sql_array([<<~SQL, target_id, origin_id])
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

  def validate_history_locality
    other_ids = [parent_id, combined_into_id].compact
    related = self.class.where(id: other_ids)
    if persisted?
      related = related.or(self.class.where(parent_id: id))
      related = related.or(self.class.where(combined_into_id: id)) unless @predecessor_groups
    end
    errors.add(:locality, 'must match the linked buildings') if related.where.not(locality_id: locality_id).exists?
  end

  def validate_predecessor_groups
    if @predecessor_groups.any? { |group| !%w[split combination].include?(group.transition_type) }
      errors.add(:base, 'Choose a split or combination.')
    end
    if @predecessor_groups.flat_map(&:predecessor_ids).any? { |id| !id.is_a?(Integer) }
      errors.add(:base, 'Select valid earlier buildings.')
    end
    split_ids = @predecessor_groups.select { |group| group.transition_type == 'split' }.flat_map(&:predecessor_ids)
    errors.add(:base, 'Select only one building to split from.') if split_ids.size > 1

    @combining_buildings = {}
    @predecessor_groups.select { |group| group.transition_type == 'combination' }.each do |group|
      year = Integer(group.effective_year.to_s, 10, exception: false)
      if group.effective_year.present? && year.nil?
        errors.add(:base, 'The combination year must be a whole number.')
      elsif year && !self.class.type_for_attribute('combined_year').serializable?(year)
        errors.add(:base, 'The combination year is out of range.')
      end
      group.predecessor_ids.each do |unit_id|
        errors.add(:base, 'Select each earlier dwelling only once for a combination.') if @combining_buildings.key?(unit_id)
        @combining_buildings[unit_id] = year
      end
    end
    validate_combining_buildings
  end

  def validate_combining_buildings
    units = self.class.uncached { self.class.where(id: @combining_buildings.keys).to_a }
    if units.size != @combining_buildings.size || units.any? { |unit| unit.id == id || unit.locality_id != locality_id }
      errors.add(:base, 'Select different buildings in the same locality for the combination.')
    elsif units.any? { |unit| unit.combined_into_id && unit.combined_into_id != id }
      errors.add(:base, 'An earlier dwelling is already linked to another combined building.')
    elsif id && units.any? { |unit| history_cycle?(:combined_into, id, unit.id) }
      errors.add(:base, 'The combination would create a cycle.')
    end
  end

  def save_combining_buildings
    combined_from.where.not(id: @combining_buildings.keys).update_all(combined_into_id: nil, combined_year: nil)
    @combining_buildings.group_by { |_unit_id, year| year }.each do |year, units|
      self.class.where(id: units.map(&:first)).update_all(combined_into_id: id, combined_year: year)
    end
    association(:combined_from).reset
    @predecessor_groups = @combining_buildings = nil
  end

  def clear_combination_links
    self.class.lock_history
    combined_from.update_all(combined_into_id: nil, combined_year: nil)
  end
end
