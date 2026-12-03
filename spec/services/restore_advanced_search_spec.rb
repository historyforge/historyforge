# frozen_string_literal: true

require 'rails_helper'

RSpec.describe RestoreAdvancedSearch do
  let(:search_key) { 'People::MainController' }
  let(:action) { 'index' }
  let(:session) { {} }
  let(:fields) { %w[name age] }
  let(:criteria) do
    { s: { name_eq: 'John' }, scope: 'all', sort: { '0' => { colId: 'name', sort: 'desc' } } }
  end

  def restore(params)
    described_class.call(params:, user:, session:, search_key:, action:)
  end

  def columns
    described_class.columns(user:, session:, search_key:)
  end

  def save_columns(fields)
    described_class.update_columns(fields:, user:, session:, search_key:)
  end

  [false, true].each do |authenticated|
    context(authenticated ? 'with an authenticated user' : 'with a guest user') do
      let(:user) { create(:user) if authenticated }

      it 'returns nil when there is no saved search or active criteria' do
        expect(restore({})).to be_nil
        expect(restore(scope: 'on')).to be_nil
        expect(columns).to be_blank
      end

      it 'saves criteria independently of columns and restores only criteria' do
        expect(restore(criteria.merge(f: ['name']))).to be_nil
        expect(columns).to be_blank

        save_columns(fields)
        expect(restore(criteria.merge(f: ['name']))).to be_nil
        expect(columns).to eq(fields)
        restored = restore({}).with_indifferent_access
        expect(restored).to include(criteria.deep_stringify_keys.merge('action' => action))
        expect(restored).not_to have_key('f')
      end

      it 'uses columns already stored alongside criteria' do
        legacy_params = criteria.merge(f: fields).deep_stringify_keys
        if user
          user.search_params.create!(model: search_key, params: legacy_params)
        else
          session[:searches] = { search_key => legacy_params }
        end

        expect(columns).to eq(fields)
        restored = restore({}).with_indifferent_access
        expect(restored).to include(criteria.deep_stringify_keys)
        expect(restored).not_to have_key('f')
      end

      it 'does not restore or replace criteria for an exact result URL' do
        save_columns(fields)
        restore(criteria)
        expect(restore(results: '1', f: ['name'])).to be_nil
        expect(restore({}).with_indifferent_access).to include(criteria.deep_stringify_keys)
        expect(columns).to eq(fields)
      end

      it 'clears criteria on reset and leaves saved columns without a restore redirect' do
        save_columns(fields)
        restore(criteria)
        expect(restore(reset: true)).to eq({ action: })
        expect(columns).to eq(fields)
        expect(restore({})).to be_nil
      end

      it 'clears saved columns independently of criteria' do
        save_columns(fields)
        restore(criteria)
        save_columns([])
        expect(columns).to be_blank
        expect(restore({}).with_indifferent_access).to include(criteria.deep_stringify_keys)
      end
    end
  end
end
