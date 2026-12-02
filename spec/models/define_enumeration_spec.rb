# frozen_string_literal: true

require 'active_model'
require 'active_support/concern'
require 'active_support/core_ext/class/attribute'
require 'active_support/core_ext/object/deep_dup'
require_relative '../../app/models/concerns/define_enumeration'

RSpec.describe DefineEnumeration do
  let(:base_class) do
    Class.new do
      include ActiveModel::Validations
      include DefineEnumeration

      attr_accessor :page_side, :check_page_side

      define_enumeration :page_side, %w[A B], strict: true, if: :check_page_side
    end
  end

  it 'uses subclass choices without changing the inherited condition or sibling validation' do
    overridden_class = Class.new(base_class) do
      define_enumeration :page_side, %w[A B C D], strict: true
    end
    sibling_class = Class.new(base_class)

    expect(overridden_class.page_side_choices).to eq(%w[A B C D])

    [base_class, sibling_class].each do |record_class|
      expect(record_class.page_side_choices).to eq(%w[A B])
      record = record_class.new
      record.page_side = 'C'
      record.check_page_side = true
      expect(record).to be_invalid
    end

    record = overridden_class.new
    record.check_page_side = true
    record.page_side = 'C'
    expect(record).to be_valid

    record.page_side = 'X'
    expect(record).to be_invalid

    record.check_page_side = false
    expect(record).to be_valid
  end

  it 'returns fresh choices without exposing the values used for validation' do
    choices = base_class.page_side_choices
    choices.first.replace('C')
    choices << 'D'

    expect(base_class.page_side_choices).to eq(%w[A B])
    record = base_class.new
    record.page_side = 'A'
    record.check_page_side = true
    expect(record).to be_valid
  end
end
