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
      AuditLog.where(loggable: person).delete_all
      person.names.delete_all
      person.localities.clear
      person.delete
    end
    @record.locality.destroy!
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

  it 'recalculates the stored birth year after an age correction commits' do
    @record.update!(person: @person)
    @other_record = create(:census1920_record, person: @person, age: 36, locality: @record.locality)

    Person.transaction do
      @record.update!(age: 38)
      expect(@person.reload.birth_year).to eq(1882)
    end

    expect(@person.reload.birth_year).to eq(1878)
  end

  it 'recalculates the stored birth year after a recorded birth year is corrected' do
    @other_record = create(:census1900_record, person: @person, birth_year: 1884, locality: @record.locality)
    expect(@person.reload.birth_year).to eq(1884)

    @other_record.update!(birth_year: 1886)

    expect(@person.reload.birth_year).to eq(1886)
  end

  it 'clears the estimate when the only linked evidence is unlinked' do
    @record.update!(person: @person)
    expect(@person.reload.birth_year).to eq(1880)

    @record.update!(person: nil)

    expect(@person.reload).to have_attributes(birth_year: nil, is_birth_year_estimated: true)
  end

  it 'updates both people when census evidence is reassigned' do
    @other_person = create(:person)
    @record.update!(person: @person)
    @other_record = create(:census1920_record, person: @other_person, age: 36, locality: @record.locality)
    expect(@person.reload.birth_year).to eq(1880)
    expect(@other_person.reload.birth_year).to eq(1884)

    @record.update!(person: @other_person)

    expect(@person.reload.birth_year).to be_nil
    expect(@other_person.reload.birth_year).to eq(1882)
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

  it 'preserves an exact birth year across linking, correcting, and deleting evidence' do
    @person.update!(birth_year: 1885, is_birth_year_estimated: false)

    @record.update!(person: @person)
    expect(@person.reload).to have_attributes(birth_year: 1885, is_birth_year_estimated: false)

    @record.update!(age: 38)
    expect(@person.reload).to have_attributes(birth_year: 1885, is_birth_year_estimated: false)

    @record.destroy!
    expect(@person.reload).to have_attributes(birth_year: 1885, is_birth_year_estimated: false)
  end
end
