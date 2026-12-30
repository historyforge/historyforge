# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Census person links at transaction boundaries', type: :model do
  # These examples must cross a real commit, not a savepoint inside a fixture transaction.
  self.use_transactional_tests = false

  before do
    @user = create(:active_user)
    @person = create(:person)
    @record = create(:census1910_record, age: 30)
  end

  after do
    # Remove only records owned by this example; preserve the suite's seed data.
    [@record, @other_record].compact.each do |record|
      record.destroy! unless record.destroyed?
    end
    [@person, @other_person].compact.each do |person|
      # Destroy through the associations so committed search documents are removed too.
      person.reload.destroy!
      AuditLog.where(loggable: person).delete_all
    end
    @record.locality.destroy!
    @other_locality&.destroy!
    @user.destroy!
    Current.reset
  end

  it 'applies names, locality, birth-year estimates, and attributed audit history only after commit' do
    PaperTrail.request(whodunnit: @user.id.to_s) do
      Person.transaction do
        @record.update!(person: @person)
        expect(@person.audit_logs.where('message LIKE ?', 'Connected to%')).to be_empty
        expect(@person.localities).not_to include(@record.locality)
        expect(@person.reload.birth_year).to be_nil
      end
    end

    logs = @person.audit_logs.where('message LIKE ?', 'Connected to 1910%')
    expect(logs.count).to eq(1)
    expect(logs.first.user_id).to eq(@user.id)
    expect(@person.reload.localities).to include(@record.locality)
    expect(@person).to have_attributes(birth_year: 1880, is_birth_year_estimated: true)
    expect(@person.names.pluck(:first_name)).to include(@record.first_name)

    @record.update!(notes: 'Unrelated correction')
    expect(logs.count).to eq(1)
  end

  it 'leaves no link, name, locality, birth-year estimate, or audit side effects on rollback' do
    original_names = @person.names.pluck(:id)
    original_logs = @person.audit_logs.pluck(:id)
    Person.transaction do
      @record.update!(person: @person)
      raise ActiveRecord::Rollback
    end

    expect(@record.reload.person_id).to be_nil
    expect(@person.names.pluck(:id)).to eq(original_names)
    expect(@person.audit_logs.pluck(:id)).to eq(original_logs)
    expect(@person.localities).not_to include(@record.locality)
    expect(@person.reload.birth_year).to be_nil
  end

  it 'does not generate a Person for a deleted row when only one populated schedule remains' do
    @other_record = create(:census1920_record, locality: @record.locality, reviewed_at: Time.current)
    expect(@other_record.person_id).to be_nil

    expect { @other_record.destroy! }.not_to change(Person, :count)
    expect(Census1920Record.exists?(@other_record.id)).to be(false)
  end

  it 'records the connection after generating a person from the census row' do
    result = PaperTrail.request(whodunnit: @user.id.to_s) do
      People::GenerateFromCensusRecord.call(record: @record)
    end
    @other_person = result.person

    expect(@record.reload.person).to eq(@other_person)
    logs = @other_person.audit_logs.where('message LIKE ?', 'Connected to 1910%')
    expect(logs.count).to eq(1)
    expect(logs.first.user_id).to eq(@user.id)
  end

  it 'runs the persisted link effects once when the queued match job is retried' do
    @other_locality = create(:locality)
    name = { first_name: @person.first_name, last_name: @person.last_name, sex: @person.sex }
    @other_record = create(:census1900_record, **name, person: @person, age: 20, locality: @other_locality)
    @record.update!(**name, middle_name: 'June', age: 26)
    expect(@person.reload.birth_year).to eq(1880)
    expect(@person.localities).to contain_exactly(@other_locality)

    MatchCensusToPersonRecordJob.perform_later(1910, @record.id)

    expect(@record.reload.person).to eq(@person)
    expect(@person.reload.birth_year).to eq(1882)
    expect(@person.localities).to contain_exactly(@other_locality, @record.locality)
    expect(@record.middle_name).to eq('June')
    preferred = @person.names.sole
    expect(preferred).to have_attributes(name: @person.name, searchable_name: @person.name, is_primary: true)
    expect(@person.variant_names).to be_empty
    audits = @person.audit_logs.where(message: "Connected to 1910 Census Record for #{@record.name}")
    audit = audits.sole

    MatchCensusToPersonRecordJob.perform_later(1910, @record.id)

    expect(audits.reload).to eq([audit])
    expect(@record.reload.person).to eq(@person)
    expect(@person.reload.names.sole).to eq(preferred)
    expect(@person.variant_names).to be_empty
  end

  it 'refreshes both estimates when age and birthplace corrections commit together' do
    @record.update!(person: @person, pob: 'New York')
    @other_record = create(:census1920_record, person: @person, age: 36, locality: @record.locality)

    Person.transaction do
      @record.update!(age: 38, pob: 'France')
      expect(@person.reload).to have_attributes(birth_year: 1882, pob: 'New York')
    end

    expect(@person.reload).to have_attributes(birth_year: 1878, pob: 'France')
  end

  it 'refreshes only estimated birthplace on a birthplace correction and ignores a rolled back correction' do
    @person.update!(birth_year: 1885, is_birth_year_estimated: false)
    @record.update!(person: @person, pob: 'New York')

    Person.transaction do
      @record.update!(pob: 'France')
      expect(@person.reload.pob).to eq('New York')
      raise ActiveRecord::Rollback
    end
    expect(@record.reload.pob).to eq('New York')
    expect(@person.reload.pob).to eq('New York')

    @record.update!(pob: 'France')

    expect(@person.reload).to have_attributes(birth_year: 1885, is_birth_year_estimated: false,
                                             pob: 'France', is_pob_estimated: true)
  end

  it 'uses remaining birthplace evidence when a correction clears the source and clears the last estimate' do
    @record.update!(person: @person, pob: 'New York')
    @other_record = create(:census1920_record, person: @person, locality: @record.locality, pob: 'Italy')
    expect(@person.reload.pob).to eq('New York')

    @record.update!(pob: nil)
    expect(@person.reload).to have_attributes(pob: 'Italy', is_pob_estimated: true)

    @other_record.update!(pob: nil)
    expect(@person.reload).to have_attributes(pob: nil, is_pob_estimated: true)
  end

  it 'preserves exact birthplace when refreshing an estimated birth year' do
    @person.update!(pob: 'Italy', is_pob_estimated: false)
    @record.update!(person: @person, pob: 'New York')
    expect(@person.reload.birth_year).to eq(1880)

    @record.update!(age: 38, pob: 'France')

    expect(@person.reload).to have_attributes(birth_year: 1872, is_birth_year_estimated: true,
                                             pob: 'Italy', is_pob_estimated: false)
  end

  it 'recalculates the stored birth year after a recorded birth year is corrected' do
    @other_record = create(:census1900_record, person: @person, birth_year: 1884, locality: @record.locality)
    expect(@person.reload.birth_year).to eq(1884)

    @other_record.update!(birth_year: 1886)

    expect(@person.reload.birth_year).to eq(1886)
  end

  it 'clears the birth year and birthplace estimates when the only linked evidence is unlinked' do
    @record.update!(person: @person, pob: 'New York')
    expect(@person.reload).to have_attributes(birth_year: 1880, pob: 'New York')

    @record.update!(person: nil)

    expect(@person.reload).to have_attributes(birth_year: nil, is_birth_year_estimated: true,
                                             pob: nil, is_pob_estimated: true)
  end

  it 'updates both people when census evidence is reassigned' do
    @other_person = create(:person)
    @record.update!(person: @person, pob: 'New York')
    @other_record = create(:census1920_record, person: @other_person, age: 36, locality: @record.locality, pob: 'Italy')
    expect(@person.reload).to have_attributes(birth_year: 1880, pob: 'New York')
    expect(@other_person.reload).to have_attributes(birth_year: 1884, pob: 'Italy')

    @record.update!(person: @other_person)

    expect(@person.reload).to have_attributes(birth_year: nil, pob: nil)
    expect(@other_person.reload).to have_attributes(birth_year: 1882, pob: 'New York')
  end

  it 'recalculates the estimate from the remaining evidence after deletion' do
    @record.update!(person: @person)
    @other_record = create(:census1920_record, person: @person, age: 36, locality: @record.locality)
    expect(@person.reload.birth_year).to eq(1882)

    @record.destroy!

    expect(@person.reload.birth_year).to eq(1884)

    @other_record.destroy!

    expect(@person.reload.birth_year).to be_nil
  end

  it 'uses remaining birthplace evidence after deletion and clears the estimate when none remains' do
    @record.update!(person: @person, pob: 'New York')
    @other_record = create(:census1920_record, person: @person, locality: @record.locality, pob: 'Italy')
    expect(@person.reload).to have_attributes(pob: 'New York', is_pob_estimated: true)

    Person.transaction do
      @record.destroy!
      expect(@person.reload.pob).to eq('New York')
      raise ActiveRecord::Rollback
    end
    expect(@record.reload).to be_persisted
    expect(@person.reload.pob).to eq('New York')

    @record.destroy!
    expect(@person.reload).to have_attributes(pob: 'Italy', is_pob_estimated: true)

    @other_record.destroy!
    expect(@person.reload).to have_attributes(pob: nil, is_pob_estimated: true)
  end

  it 'preserves an exact birth year and birthplace across linking, correcting, and deleting evidence' do
    exact_birth_details = { birth_year: 1885, is_birth_year_estimated: false, pob: 'France', is_pob_estimated: false }
    @person.update!(exact_birth_details)

    @record.update!(person: @person, pob: 'New York')
    expect(@person.reload).to have_attributes(exact_birth_details)

    @record.update!(age: 38)
    expect(@person.reload).to have_attributes(exact_birth_details)

    @record.destroy!
    expect(@person.reload).to have_attributes(exact_birth_details)
  end
end
