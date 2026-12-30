# frozen_string_literal: true

require 'rails_helper'
require 'rake'

RSpec.describe 'photographs:recover_dates' do
  def photo(label, **attributes)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(date_text: label, **attributes,
                         file: { io: file, filename: 'favicon.png', content_type: 'image/png' })
    end
  end

  def run_task(apply: nil)
    previous = ENV.values_at('APPLY', 'REPORT')
    Dir.mktmpdir do |dir|
      ENV['REPORT'] = File.join(dir, 'report.jsonl')
      ENV['APPLY'] = apply
      Rake.with_application do
        Rake::Task.define_task(:environment)
        load Rails.root.join('lib/tasks/photographs.rake')
        Rake::Task['photographs:recover_dates'].invoke
      end
      File.readlines(ENV.fetch('REPORT')).map { |line| JSON.parse(line) }.index_by { |row| row.fetch('id') }
    end
  ensure
    ENV['APPLY'], ENV['REPORT'] = previous
  end

  it 'previews and saves inclusive approximate intervals once through normal versioned saves' do
    asset = photo('ca. 1938-1940', reviewed_at: Time.current)
    with_versioning do
      expect(run_task.fetch(asset.id)).to include('status' => 'candidate', 'date_start' => '1938-01-01',
                                                  'date_end' => '1940-12-31', 'approximate' => true)
      expect(asset.reload.date_start).to be_nil
      expect { run_task(apply: '1') }.to change { asset.versions.count }.by(1)
      expect(asset.reload).to have_attributes(date_type: 'years', date_start: Date.new(1938, 1, 1),
                                              date_end: Date.new(1940, 12, 31), date_text: 'ca. 1938-1940')
      expect { run_task(apply: '1') }.not_to(change { asset.versions.count })
    end
  end

  it 'checks the assessment caption before recovering transcription errors or missing labels' do
    caption = 'Tax assessment photograph taken in 1954 for the purposes of government appraisal.'
    corrected = ['9154', '1054', nil].map { |label| photo(label, caption:) }
    conflict = photo('1957', caption:)
    unsupported = photo('9154')
    rows = run_task(apply: '1')
    expect(corrected.map { |p| p.reload.date_start }).to all(eq(Date.new(1954, 1, 1)))
    expect(corrected.map(&:date_text)).to eq(['9154', '1054', nil])
    expect(rows.fetch(conflict.id)).to include('status' => 'review', 'caption_date' => '1954')
    expect(rows.fetch(unsupported.id)).to include('status' => 'review')
    expect([conflict, unsupported].map { |p| p.reload.date_start }).to all(be_nil)
  end

  it 'reports conflicting snapshots and removed labels without undoing edits' do
    map = photo('2024-07-26', date_type: :day, date_start: Date.new(1926, 7, 13))
    removed = photo('1982')
    with_versioning do
      map.update!(date_start: nil)
      removed.update!(date_text: nil)
    end
    rows = run_task(apply: '1')
    expect(rows.fetch(map.id)).to include('status' => 'review',
                                          'previous_dates' => include('date_start' => '1926-07-13'))
    expect(rows.fetch(removed.id)).to include('status' => 'review', 'previous_label' => '1982')
    expect(map.reload.date_start).to be_nil
  end

  it 'leaves existing dates and incomplete ranges intact' do
    dated = photo('1954', date_start: Date.new(1900))
    partial = photo('1900-1920', date_type: :years, date_end: Date.new(1919, 12, 31))
    rows = run_task(apply: '1')
    expect(rows.fetch(dated.id).fetch('status')).to eq('existing')
    expect(dated.reload.date_start).to eq(Date.new(1900))
    expect(rows.fetch(partial.id).fetch('status')).to eq('review')
    expect(partial.reload.date_start).to be_nil
  end
end

RSpec.describe Photographs::DateLabel do
  it 'keeps the precision stated in the original' do
    expect(described_class.parse('1956?')).to have_attributes(date_type: 'year', date_start: Date.new(1956),
                                                              date_end: nil, approximate: true)
    expect(described_class.parse('Sept 1937').date_start).to eq(Date.new(1937, 9, 1))
    expect(described_class.parse('May 6, 1953').date_start).to eq(Date.new(1953, 5, 6))
    expect(described_class.parse('ca.1899-ca.1912').date_end).to eq(Date.new(1912, 12, 31))
    expect(described_class.parse('1950s?')).to have_attributes(date_start: Date.new(1950),
                                                               date_end: Date.new(1959, 12, 31))
  end

  it 'rejects unsupported dates without guessing' do
    ['1954-02-29', '1960-1950', 'Bef. 1957', '205', '1954 map', '1954 or 1955'].each do |text|
      expect(described_class.parse(text)).to be_nil
    end
  end
end
