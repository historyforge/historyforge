# frozen_string_literal: true

require 'rails_helper'

RSpec.describe MediaDateBehavior do
  [Audio, Video, Narrative, Photograph].each do |model|
    context "with #{model}" do
      def dates_for(attributes)
        record = model.new(attributes)
        record.valid?
        [record.date_start, record.date_end]
      end

      let(:model) { model }

      it 'supports historical year ranges spanning different years' do
        expect(dates_for(date_type: :years, date_year: '1880', date_year_end: '1910'))
          .to eq([Date.new(1880, 1, 1), Date.new(1910, 12, 31)])
      end

      it 'includes the last day of a leap-year month' do
        expect(dates_for(date_type: :months, date_year: '1903', date_month: '1',
                         date_year_end: '1904', date_month_end: '2'))
          .to eq([Date.new(1903, 1, 1), Date.new(1904, 2, 29)])
      end

      it 'supports exact day ranges' do
        expect(dates_for(date_type: :days, date_year: '1900', date_month: '1', date_day: '2',
                         date_year_end: '1901', date_month_end: '3', date_day_end: '4'))
          .to eq([Date.new(1900, 1, 2), Date.new(1901, 3, 4)])
      end

      it 'leaves unspecified dates empty' do
        expect(dates_for(date_type: :years, date_year: '', date_year_end: ''))
          .to eq([nil, nil])
      end
    end
  end
end

RSpec.describe MediaDateBehavior, 'editing persisted dates' do
  let(:audio) do
    Audio.create!(created_by: create(:active_user), date_type: :months, date_year: '1903', date_month: '1',
                  date_year_end: '1904', date_month_end: '2')
  end

  it 'keeps both dates on unrelated saves even after reading a date component' do
    record = Audio.find(audio.id)
    expect(record.date_year).to eq(1903)
    record.update!(caption: 'Main Street')
    expect(record.reload).to have_attributes(date_start: Date.new(1903, 1, 1), date_end: Date.new(1904, 2, 29))
  end

  it 'preserves omitted components and discards pending inputs on reload' do
    audio.date_year = '1899'
    audio.reload.update!(date_month: '08')
    expect(audio.reload).to have_attributes(date_start: Date.new(1903, 8, 1), date_end: Date.new(1904, 2, 29))
  end

  it 'still replaces a range with a single year and accepts an explicit blank' do
    record = Audio.find(audio.id)
    record.update!(date_type: :year, date_year: '1910')
    expect(record.reload.attributes.values_at('date_start', 'date_end')).to eq([Date.new(1910, 1, 1), nil])
    record.update!(date_year: '')
    expect(record.reload.attributes.values_at('date_start', 'date_end')).to eq([nil, nil])
  end
end
