# frozen_string_literal: true

module Moderation
  extend ActiveSupport::Concern
  included do
    belongs_to :created_by, class_name: 'User', optional: true
    belongs_to :reviewed_by, class_name: 'User', optional: true

    def reviewed?
      reviewed_at.present?
    end

    scope :reviewed, -> { where.not(reviewed_at_column => nil) }
    scope :unreviewed, -> { where(reviewed_at_column => nil) }
    scope :recently_added, -> { where 'created_at >= ?', 3.months.ago }
    scope :recently_reviewed, -> { where 'reviewed_at >= ?', 3.months.ago }

    def self.reviewed_at_column
      "#{current_table_name}.reviewed_at"
    end
  end

  # @param reviewer [User] The user who approved the record.
  # @return [Boolean] Whether review metadata was staged without saving.
  def assign_review(reviewer)
    return false if reviewed?

    self.reviewed_at = Time.current
    self.reviewed_by = reviewer
    true
  end

  # @return [self, nil] The record after a save attempt, or nil if already reviewed.
  def review!(reviewer)
    return unless assign_review(reviewer)

    unless save
      self.reviewed_at = nil
      self.reviewed_by = nil
    end
    self
  end

  def prepare_for_review
    return if reviewed?

    self.reviewed_at = Time.current
    validate
    self.reviewed_at = nil
  end

  def reviewed?
    reviewed_at.present?
  end
end
