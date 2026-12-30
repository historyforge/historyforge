# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require 'stringio'
require 'tempfile'
require 'tmpdir'
require 'parallel'

RSpec.describe 'import:census_parallel' do
  self.use_transactional_tests = false

  let(:tag) { SecureRandom.hex(6) }
  let(:city) { "Census import #{tag}" }
  let(:locality_name) { "#{city} locality" }
  let(:rejected_locality) { "#{city} rejected" }
  let(:other_locality_name) { "#{city} other locality" }
  let(:locality) { create(:locality, name: locality_name, short_name: locality_name) }
  let(:existing) do
    create(:census1920_record, locality:, city:, ward: '2', enum_dist: '3', page_number: 7,
           page_side: 'A', line_number: 1, first_name: 'Original', last_name: "Canal #{tag}")
  end

  around do |example|
    Dir.mktmpdir do |directory|
      @lookup_directory = directory
      example.run
    end
  end

  before do
    @original_logger = ActiveRecord::Base.logger
    @versioning_enabled = PaperTrail.enabled?
    PaperTrail.enabled = true
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('HF_SITE_LOOKUP_CACHE_DIR').and_return(@lookup_directory)
    allow(Etc).to receive(:nprocessors).and_return(2)
    @user = create(:administrator)
    existing
  end

  after do
    PaperTrail.enabled = false
    ActiveRecord::Base.logger = @original_logger
    places = Locality.where(name: [locality_name, rejected_locality, other_locality_name]).to_a
    census_rows = Census1920Record.where(city:).to_a + Census1850Record.where(city:).to_a
    people = Person.where(id: census_rows.filter_map(&:person_id))
                   .or(Person.where(last_name: ["Canal #{tag}", "Railway #{tag}"])).to_a
    imported_building_ids = Address.where(city:).select(:building_id)
    buildings = Building.where(locality: places).or(Building.where(id: imported_building_ids)).to_a
    records = census_rows + people + buildings + places + [@user].compact
    records.each do |record|
      record.destroy!
      AuditLog.where(loggable: record).delete_all
      PaperTrail::Version.where(item: record).delete_all
    end
  ensure
    PaperTrail.enabled = @versioning_enabled
    Current.reset
  end

  it 'runs a dry import on workers without saving census records or related data' do
    expect do
      report = import_csv(dry_run: true)
      expect(report).to include('mode' => 'dry_run', 'total' => 3, 'successful' => 2, 'failed' => 1)
      expect(report.fetch('errors').map { |row| row.fetch('index') }).to eq([3])
    end.not_to(change { [Census1920Record.count, Person.count, Locality.count, Building.count, Address.count] })

    expect(GlobalSearch::Maintenance.new('us_federal_1920').verify).to be_empty
    expect(existing.reload.first_name).to eq('Original')
    expect(ActiveRecord::Base.logger).to equal(@original_logger)
  end

  it 'loads settings and disables PaperTrail on real workers during import and rerun' do
    expect(existing.versions).not_to be_empty
    original_version_ids = existing.versions.ids
    expect(PaperTrail.request).to be_enabled
    expected_publication = Setting.find_by!(key: 'enabled_public_1920').cast_value
    caller = Thread.current
    worker_states = Queue.new
    observe_worker = lambda do |event|
      next unless event.payload.fetch(:sql).match?(/\A(?:INSERT INTO|UPDATE) "census_1920_records"/)

      worker_states << [Thread.current, Current.settings&.fetch('enabled_public_1920'), PaperTrail.request.enabled?]
    end

    report = ActiveSupport::Notifications.subscribed(observe_worker, 'sql.active_record') do
      import_csv(dry_run: false)
    end

    expect(report).to include('mode' => 'import', 'total' => 3, 'successful' => 2, 'failed' => 1)
    expect(report.fetch('errors').map { |row| row.fetch('index') }).to eq([3])
    expect(report.fetch('warnings')).to be_empty
    states = Array.new(worker_states.size) { worker_states.pop }
    expect(states).not_to be_empty
    expect(states.map(&:first)).not_to include(caller)
    expect(states.map { |_, enabled, versioning| [enabled, versioning] }).to all(eq([expected_publication, false]))
    expect(PaperTrail.request).to be_enabled
    expect(ActiveRecord::Base.logger).to equal(@original_logger)
    expect(existing.reload.first_name).to eq('Updated')
    expect(existing.versions.ids).to match_array(original_version_ids)
    imported = Census1920Record.find_by!(city:, first_name: 'New')
    expect(imported).to be_reviewed
    person_id = imported.person_id
    expect(person_id).to be_present
    expect(imported.building.addresses.first.name).to eq('Foundry')
    expect(imported.building).to have_attributes(lat: BigDecimal('42.441'), lon: BigDecimal('-76.492'))
    expect(imported.versions).to be_empty
    expect(Locality.exists?(name: rejected_locality)).to be(false)

    expect do
      repeat = import_csv(dry_run: false, new_name: 'Revised')
      expect(repeat).to include('successful' => 2, 'failed' => 1)
      expect(repeat.fetch('warnings')).to be_empty
    end.not_to(change { [Census1920Record.count, Person.count, Locality.count, Building.count, Address.count] })
    expect(imported.reload).to have_attributes(first_name: 'Revised', person_id:)
    expect(GlobalSearch::Maintenance.new('us_federal_1920').verify).to be_empty
    expect(imported.versions).to be_empty
    expect(ActiveRecord::Base.logger).to equal(@original_logger)
  end

  it 'reports optional Person generation failure without rejecting the reviewed Census row' do
    contents = census_csv('New', race: nil)
    warning = { 'index' => 2, 'warnings' => ["Person generation failed: Race can't be blank"] }
    allow(Rails.logger).to receive(:warn).and_call_original

    dry_run = import_csv(dry_run: true, contents:)
    expect(dry_run).to include('successful' => 2, 'failed' => 1, 'warnings' => [warning])
    expect(Census1920Record.where(city:).ids).to eq([existing.id])

    report = import_csv(dry_run: false, contents:)
    expect(report).to include('successful' => 2, 'failed' => 1, 'warnings' => [warning])
    expect(report.fetch('errors').pluck('index')).to eq([3])
    row = Census1920Record.find_by!(city:, line_number: 2)
    expect(row).to be_reviewed
    expect(row.person_id).to be_nil
    expect(Rails.logger).to have_received(:warn).with(
      "Person generation failed for census us_federal_1920 row #{row.id}. Invalid fields: race"
    ).once

    text = import_csv(dry_run: false, contents:, json_output: false)
    expect(text).to include("Row 2: Person generation failed: Race can't be blank")
    expect(text).to include('Successfully imported 2 of 3 census records.')
  end

  it 'reports a review validation failure and rolls back the unreviewed row and its address' do
    import_city = city
    reject_review = lambda do |record|
      if record.city == import_city && record.line_number == 2 && record.reviewed?
        record.errors.add(:base, 'This Census row cannot be reviewed')
      end
    end
    Census1920Record.set_callback(:validate, :before, reject_review)

    [true, false].each do |dry_run|
      report = import_csv(dry_run:)
      expect(report).to include('successful' => 1, 'failed' => 2)
      expect(report.fetch('errors').pluck('index')).to eq([2, 3])
      expect(report.fetch('errors').first.fetch('errors').join).to include('This Census row cannot be reviewed')
      expect(Census1920Record.exists?(city:, line_number: 2)).to be(false)
      addresses = Address.joins(:building).where(buildings: { locality_id: locality.id })
      expect(addresses.exists?(name: 'Foundry', house_number: '12')).to be(false)
    end
  ensure
    Census1920Record.skip_callback(:validate, :before, reject_review)
  end

  it 'preserves the caller logger and settings when rejecting a CSV header' do
    caller_settings = { 'caller' => 'original settings' }
    Current.settings = caller_settings

    expect { import_csv(dry_run: true, contents: "id,City\n1,#{city}\n") }
      .to raise_error(ArgumentError, "CSV file must not contain an 'id' column.")

    expect(ActiveRecord::Base.logger).to equal(@original_logger)
    expect(Current.settings).to equal(caller_settings)
    expect(PaperTrail.request).to be_enabled
  end

  it 'uses the exact locality name to update only the intended sheet line on repeated imports' do
    locality.update!(short_name: "Original short name #{tag}")
    # A matching line initially exists only outside the intended locality.
    existing.update!(line_number: 9)
    other_row = competing_sheet_line
    other_locality_id = other_row.locality_id

    report = import_csv(dry_run: false, contents: single_row_csv(first_name: 'Imported'))
    expect(report).to include('successful' => 1, 'failed' => 0)
    imported = Census1920Record.find_by!(city:, locality:, line_number: 1)
    expect(imported.first_name).to eq('Imported')

    report = import_csv(dry_run: false, contents: single_row_csv(first_name: 'Corrected'))
    expect(report).to include('successful' => 1, 'failed' => 0)
    expect(imported.reload).to have_attributes(first_name: 'Corrected', locality_id: locality.id)
    expect(other_row.reload).to have_attributes(first_name: 'Unrelated', locality_id: other_locality_id)
    expect(locality.reload.short_name).to eq("Original short name #{tag}")
    expect(Census1920Record.where(city:).ids).to contain_exactly(existing.id, imported.id, other_row.id)
  end

  it 'updates a unique sheet line without a locality column and rejects an ambiguous sheet line' do
    report = import_csv(dry_run: false, contents: single_row_csv(first_name: 'Unique match', include_locality: false))
    expect(report).to include('successful' => 1, 'failed' => 0)
    expect(existing.reload).to have_attributes(first_name: 'Unique match', locality_id: locality.id)
    other_row = competing_sheet_line

    report = import_csv(dry_run: false, contents: single_row_csv(first_name: 'Ambiguous match', include_locality: false))

    expect(report).to include('successful' => 0, 'failed' => 1)
    expect(report.fetch('errors').sole.fetch('errors').join).to match(/multiple census rows.*locality/i)
    expect(existing.reload.first_name).to eq('Unique match')
    expect(other_row.reload.first_name).to eq('Unrelated')
  end

  it 'updates an early schedule without querying an enumeration district column' do
    record = create(:census1850_record, locality:, city:, ward: 2, page_number: 7, page_side: 'A', line_number: 1,
                                       first_name: 'Early original', last_name: "Canal #{tag}", family_id: '1',
                                       occupation: 'Carpenter', county: 'Tompkins', state: 'New York', sex: 'F', race: 'W')

    contents = single_row_csv(first_name: 'Early correction', year: 1850)
    report = import_csv(dry_run: false, contents:, year: 1850)

    expect(report).to include('successful' => 1, 'failed' => 0, 'warnings' => [])
    expect(Census1850Record.where(city:).ids).to eq([record.id])
    expect(record.reload).to have_attributes(first_name: 'Early correction', locality_id: locality.id)
  end

  def competing_sheet_line
    other_locality = create(:locality, name: other_locality_name, short_name: other_locality_name)
    create(:census1920_record, locality: other_locality, city:, ward: '2', enum_dist: '3', page_number: 7,
           page_side: 'A', line_number: 1, first_name: 'Unrelated')
  end

  def single_row_csv(first_name:, year: 1920, include_locality: true)
    csv = CSV.parse(census_csv('New'), headers: true)
    csv.delete('Locality') unless include_locality
    csv.delete('Enum Dist') if year == 1850
    row = csv.first
    row['First Name'] = first_name
    CSV.generate { |output| output << row.headers << row.fields }
  end

  def import_csv(dry_run:, new_name: 'New', contents: nil, json_output: true, year: 1920)
    output = StringIO.new
    original_stdout = $stdout
    Tempfile.create(['historyforge-census', '.csv']) do |csv|
      csv.write(contents || census_csv(new_name))
      csv.flush

      $stdout = output
      Rake.with_application do
        Rake::Task.define_task(:environment)
        load Rails.root.join('lib/tasks/import.rake')
        Rake::Task['import:census_parallel'].invoke(year.to_s, csv.path, dry_run.to_s, json_output.to_s)
      end
    end
    json_output ? JSON.parse(output.string.lines.last) : output.string
  ensure
    $stdout = original_stdout
  end

  def census_csv(new_name, race: 'W')
    <<~CSV
      City,Ward,Enum Dist,Sheet,Side,Line,First Name,Last Name,Family No.,Dwelling No.,Occupation,County,State,Relation to Head,Sex,Race,Locality,House No.,Street Name,Latitude,Longitude
      #{city},2,3,7,A,1,Updated,Canal #{tag},1,1,Carpenter,Tompkins,New York,Head,F,W,#{locality_name},10,Foundry,,
      #{city},2,3,7,A,2,#{new_name},Railway #{tag},2,2,Carpenter,Tompkins,New York,Head,F,#{race},#{locality_name},12,Foundry,42.441,-76.492
      #{city},2,3,7,A,3,,Invalid #{tag},3,3,Carpenter,Tompkins,New York,Head,F,W,#{rejected_locality},14,Rejected Street,,
    CSV
  end
end
