# frozen_string_literal: true

require 'rails_helper'
require 'tmpdir'

RSpec.describe 'Shared site lookup caches', type: :model do
  self.use_transactional_tests = false

  around do |example|
    Dir.mktmpdir('hf-site-lookups') do |directory|
      @cache_directory = Pathname.new(directory)
      example.run
    end
  end

  before do
    allow(SiteLookupCache).to receive(:directory).and_return(@cache_directory)
  end

  after do
    [@second_locality, @first_locality, @page].compact.each do |record|
      record.destroy! if record.persisted?
    end
  end

  def queries_from(table)
    queries = []
    subscriber = lambda do |*args|
      query = args.last.fetch(:sql)
      queries << query if query.include?(%(FROM "#{table}"))
    end
    ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record') { yield }
    queries
  end

  it 'propagates a cold FileStore loader error without retrying it' do
    error = IOError.new('Lookup source could not be read')
    calls = 0

    expect do
      SiteLookupCache.fetch('failing-source') do
        calls += 1
        raise error
      end
    end.to raise_error(IOError) { |raised| expect(raised).to equal(error) }
    expect(calls).to eq(1)
  end

  it 'propagates a loader error once when caching is disabled' do
    allow(SiteLookupCache).to receive(:directory).and_return(nil)
    error = Errno::EIO.new('Lookup source')
    calls = 0

    expect do
      SiteLookupCache.fetch('failing-source') do
        calls += 1
        raise error
      end
    end.to raise_error(Errno::EIO) { |raised| expect(raised).to equal(error) }
    expect(calls).to eq(1)
  end

  it 'does not hide refresh loader errors or replace the existing entry' do
    SiteLookupCache.refresh('failed-refresh') { ['existing'] }
    error = IOError.new('Lookup source could not be refreshed')

    expect do
      SiteLookupCache.refresh('failed-refresh') { raise error }
    end.to raise_error(IOError) { |raised| expect(raised).to equal(error) }
    expect(SiteLookupCache.fetch('failed-refresh') { ['unexpected fill'] }).to eq(['existing'])
  end

  it 'loads uncached data when the shared cache lock cannot be opened' do
    @cache_directory.join('refresh.lock').mkdir
    allow(Rails.logger).to receive(:warn).and_call_original

    expect(SiteLookupCache.fetch('unavailable-lock') { ['fresh'] }).to eq(['fresh'])
    expect(Rails.logger).to have_received(:warn).with(/Could not read site lookup cache:/)
  end

  it 'returns the data already loaded if FileStore cannot write it' do
    @cache_directory.join('v1').write('This path blocks the FileStore directory.')
    allow(Rails.logger).to receive(:warn).and_call_original
    calls = 0

    result = SiteLookupCache.fetch('unavailable-store') do
      calls += 1
      [calls]
    end

    expect(result).to eq([1])
    expect(calls).to eq(1)
    expect(Rails.logger).to have_received(:warn).with(/Could not read site lookup cache:/)
  end

  it 'refreshes the locality picker after create, rename, reorder and delete' do
    original_entries = LocalityPicker.entries
    @first_locality = build(:locality)
    @first_locality.save!
    @second_locality = build(:locality)
    @second_locality.save!

    expect(LocalityPicker.entries.last(2)).to eq(
      [[@first_locality.id, @first_locality.short_name], [@second_locality.id, @second_locality.short_name]]
    )

    Locality.transaction do
      @second_locality.update!(short_name: 'New picker label')
      expect(LocalityPicker.entries.last).not_to eq([@second_locality.id, 'New picker label'])
    end
    @second_locality.move_to_top

    queries = queries_from('localities') do
      expect(LocalityPicker.entries.first).to eq([@second_locality.id, 'New picker label'])
    end
    expect(queries).to be_empty

    @second_locality.destroy!
    @first_locality.destroy!
    expect(LocalityPicker.entries).to eq(original_entries)
  end

  it 'refreshes positive and negative CMS entries after create, move and delete' do
    lookup = Cms::ApplicationPageLookup
    controller = 'SiteLookupCacheSpecController'
    expect(lookup.find(controller, 'index')).to be_nil
    expect(lookup.find(controller, 'show')).to be_nil

    @page = Cms::Page.new(controller:, action: 'index', title: 'Cache example')
    @page.save!
    expect(lookup.find(controller, 'index')).to eq(@page)

    @page.update!(title: 'Revised example')
    expect(lookup.find(controller, 'index').title).to eq('Revised example')

    Cms::Page.transaction do
      @page.update!(action: 'show')
      expect(lookup.find(controller, 'show')).to be_nil
    end
    expect(lookup.find(controller, 'show')).to eq(@page)

    queries = queries_from('cms_pages') { expect(lookup.find(controller, 'index')).to be_nil }
    expect(queries).to be_empty

    @page.destroy!
    queries = queries_from('cms_pages') { expect(lookup.find(controller, 'show')).to be_nil }
    expect(queries).to be_empty
  end

  it 'leaves the shared locality list unchanged on rollback' do
    @first_locality = build(:locality)
    @first_locality.save!
    original_entries = LocalityPicker.entries

    Locality.transaction do
      @first_locality.update!(short_name: 'Rolled back')
      raise ActiveRecord::Rollback
    end

    expect(LocalityPicker.entries).to eq(original_entries)
  end

  it 'does not fill a cold shared entry with data from a rolled-back transaction' do
    controller = 'RolledBackCacheSpecController'
    lookup = Cms::ApplicationPageLookup

    Cms::Page.transaction do
      page = Cms::Page.create!(controller:, action: 'index', title: 'Temporary page')
      expect(lookup.find(controller, 'index')).to eq(page)
      raise ActiveRecord::Rollback
    end

    queries = queries_from('cms_pages') { expect(lookup.find(controller, 'index')).to be_nil }
    expect(queries.size).to eq(1)
  end
end
