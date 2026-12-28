# frozen_string_literal: true

# == Schema Information
#
# Table name: volunteer_applications
#
#  id                    :bigint           not null, primary key
#  user_id               :integer
#  name                  :string           not null
#  email                 :string           not null
#  how_heard             :text             not null
#  locality_names        :string           default([]), not null, is an Array
#  opportunity_interests :string           default([]), not null, is an Array
#  experience            :string
#  experience_details    :text
#  other_interest        :text
#  comments              :text
#  status                :string           default("submitted"), not null
#  staff_notes           :text
#  created_at            :datetime         not null
#  updated_at            :datetime         not null
#
# Indexes
#
#  index_volunteer_applications_on_status_and_created_at  (status,created_at)
#  index_volunteer_applications_on_user_id                (user_id)
#

class VolunteerApplication < ApplicationRecord
  include Flaggable

  after_create :flag_submission

  def resolve_submission_flag!(administrator)
    flags.unresolved.where(reason: 'volunteer_application_submitted').find_each do |flag|
      flag.update!(resolved_by: administrator, resolved_at: Time.current)
    end
  end
  STATUSES = %w[submitted contacted accepted declined archived].freeze
  EXPERIENCE_OPTIONS = %w[yes no maybe].freeze

  OPPORTUNITIES = {
    'transcribing' => 'Transcribing historical records',
    'research' => 'Researching people, buildings, and neighborhoods',
    'maps' => 'Working with historic maps',
    'media' => 'Finding and describing photographs and other media',
    'connecting_sources' => 'Connecting records, photographs, and other historical sources',
    'writing' => 'Writing stories or other historical content',
    'data_review' => 'Helping review or improve existing HistoryForge data',
    'outreach' => 'Outreach, events, or community engagement',
    'technical' => 'Technical or digital project work',
    'internship' => 'Student internship',
    'other' => 'Other',
  }.freeze
  belongs_to :user, optional: true
  normalizes :locality_names, :opportunity_interests, with: ->(values) { Array(values).reject(&:blank?).uniq }
  validate :valid_opportunity_interests, if: :will_save_change_to_opportunity_interests?

  def opportunity_labels
    opportunity_interests.map { |code| OPPORTUNITIES.fetch(code, code) }
  end

  normalizes :email, with: ->(email) { email.strip.downcase }
  normalizes :experience, with: ->(value) { value.presence }
  validates :name, :email, :how_heard, presence: true
  validates :email, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :status, inclusion: { in: STATUSES }
  validates :experience, inclusion: { in: EXPERIENCE_OPTIONS }, allow_nil: true
  private

  def flag_submission
    flags.create!(reason: 'volunteer_application_submitted', message: 'Volunteer Application Submitted')
  end

  def valid_opportunity_interests
    allowed = OPPORTUNITIES.keys
    errors.add(:opportunity_interests, 'contains an unavailable choice') if (opportunity_interests - allowed).any?
  end


end
