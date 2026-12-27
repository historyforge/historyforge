# frozen_string_literal: true

class CreateDetailPageGenerations < ActiveRecord::Migration[8.1]
  def change
    create_table :detail_page_generations, id: :text, primary_key: :key do |t|
      t.uuid :token, null: false, default: -> { 'gen_random_uuid()' }
      t.timestamptz :expires_at, null: false, default: -> { "statement_timestamp() + interval '14 days'" }
      t.index :expires_at
    end
  end
end
