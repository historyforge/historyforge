# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CensusFormHint do
  def form_for(model)
    FormViewBuilder.new(:record, model.new, ActionView::Base.empty, {})
  end

  it 'reuses translated text across records but renders images with the current view' do
    first = described_class.generate(form_for(Census1950Record), :first_name, :string)
    expect(first).to be_html_safe
    expect(first).to start_with('<u>Item 7</u><br />')
    second_form = form_for(Census1950Record)
    expect(Translator).not_to receive(:translate)
    expect(second_form.template).to receive(:image_tag).with('1940/names.png').and_call_original
    second = described_class.generate(second_form, :first_name, :string)
    expect(second).to eq(first)
    expect(second).to be_html_safe
  end

  it 'keeps the column and unknown example specific to the census and input type' do
    early = form_for(Census1910Record)
    age = described_class.generate(early, :age, :integer)
    expect(age).to start_with('<u>Column 7</u><br />')
    expect(age).to include('unknown-scribble')
    expect(described_class.generate(early, :age, :string)).not_to include('unknown-scribble')
    later = described_class.generate(form_for(Census1950Record), :age, :integer)
    expect(later).to start_with('<u>Item 11</u><br />')
    expect(later).not_to include('unknown-scribble')
    expect(described_class.generate(early, :age, :integer)).to eq(age)
  end

  it 'resolves translations separately for each locale' do
    form = form_for(Census1910Record)
    english = I18n.with_locale(:en) { described_class.generate(form, :age, :integer) }
    french = I18n.with_locale(:fr) { described_class.generate(form, :age, :integer) }
    expect(french).not_to eq(english)
  end
end
