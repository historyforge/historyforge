# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CensusRecords::ReadOnlyField do
  def builder(record)
    view = CensusRecords::MainController.new.view_context
    FormViewBuilder.new(record.model_name.param_key, record, view, {})
  end

  def render_form(form)
    CensusFormGenerator.generate(form, form.object.census_definition.form_fields, autocomplete_path: '/search')
  end

  it 'reuses the label while rendering escaped values and hint images for the current view' do
    first = builder(Census1910Record.new(first_name: 'Alice'))
    expect(render_form(first)).to include('First Name', 'Alice')

    second = builder(Census1910Record.new(first_name: 'A & <B>', notes: "First\n\nSecond", age: 999))
    expect(second).not_to receive(:label)
    allow(second.template).to receive(:image_tag).and_call_original
    html = render_form(second)
    expect(second.template).to have_received(:image_tag).with('1910/names.png').at_least(:once)
    expect(html).to include('First Name', 'A &amp; &lt;B&gt;', '<p>First</p>', '<p>Second</p>', 'Un.')
    expect(html).not_to include('Alice')
  end

  it 'keeps translated labels separate when switching locales' do
    render = -> { render_form(builder(Census1910Record.new)) }
    english = I18n.with_locale(:en, &render)
    french = I18n.with_locale(:fr, &render)
    expect(english).to include('>First Name</div>')
    expect(french).to include('>First name</div>')
    expect(I18n.with_locale(:en, &render)).to eq(english)
  end

  it 'preserves the Bootstrap wrappers around coded answers, booleans and dependent fields' do
    form = builder(Census1910Record.new(sex: 'F', foreign_born: true, year_immigrated: 1901))
    doc = Nokogiri::HTML.fragment(render_form(form))
    sex = doc.at_css('.census1910_record_sex')
    expect(sex.at_css('label.pt-0.radio_buttons').text).to eq('Sex')
    expect(sex.at_css('div.col-sm-6').text).to start_with('F - Female')
    expect(sex.at_css('small.hint-bubble')['data-controller']).to eq('hint-popover')
    born = doc.at_css('.census1910_record_foreign_born[data-dependents="true"]')
    expect(born.at_css('label').text).to eq('Foreign Born')
    expect(born.at_css('.form-check').text).to start_with('Yes')
    expect(born.at_css('.form-check > div.hint-bubble')['data-action']).to eq('turbo:before-cache@document->hint-popover#disconnect')
    year = doc.at_css('.census1910_record_year_immigrated[data-depends-on="foreign_born"]')
    expect(year.at_css('.integer').text).to eq('1901')
  end
end
