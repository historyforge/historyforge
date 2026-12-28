# frozen_string_literal: true

# == Schema Information
#
# Table name: passkeys
#
#  id           :bigint           not null, primary key
#  user_id      :bigint           not null
#  label        :string           not null
#  external_id  :string           not null
#  public_key   :string           not null
#  sign_count   :integer          default(0), not null
#  last_used_at :datetime
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#
# Indexes
#
#  index_passkeys_on_external_id  (external_id) UNIQUE
#  index_passkeys_on_public_key   (public_key) UNIQUE
#  index_passkeys_on_user_id      (user_id)
#

class Passkey < ApplicationRecord
  belongs_to :user

  validates :label, presence: true
  validates :external_id, presence: true, uniqueness: true
  validates :public_key, presence: true, uniqueness: true
  validates :sign_count, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  scope :active, -> { where.not(public_key: nil) }
end
