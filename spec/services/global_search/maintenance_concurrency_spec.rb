# frozen_string_literal: true

require 'rails_helper'

# Observe actual lock contention before allowing the rebuild transaction to commit.
module SearchLockObservation
  def wait_for_writer(connection, pid, worker)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    loop do
      return if waiting_for_index?(connection, pid)
      raise 'Writer ended before waiting for the rebuild' unless worker.alive?
      raise 'Writer did not wait for rebuild' if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
    end
  end

  def waiting_for_index?(connection, pid)
    connection.select_value(<<~SQL)
      SELECT EXISTS (
        SELECT 1 FROM pg_locks
        WHERE pid = #{Integer(pid)} AND relation = 'search_documents'::regclass
          AND mode = 'RowExclusiveLock' AND NOT granted
      )
    SQL
  end
end

RSpec.shared_context 'committed Census evidence' do
  let(:maintenance) { described_class.new('us_federal_1920') }

  before do
    @locality = create(:locality)
    @person = create(:person)
    @record = create(:census1920_record, locality: @locality, person: @person,
                                         occupation: 'Teacher', reviewed_at: Time.current)
  end

  after do
    @record.reload.destroy!
    @person.destroy!
    AuditLog.where(loggable: @person).delete_all
    @locality.destroy!
    Current.reset
  end
end

RSpec.describe GlobalSearch::Maintenance, 'concurrent edit' do
  self.use_transactional_tests = false
  include_context 'committed Census evidence'

  it 'refuses a rebuild while an uncommitted edit owns the writer lock' do
    error = nil
    ApplicationRecord.transaction do
      @record.update!(occupation: 'Diver')
      error = Thread.new do
        ApplicationRecord.with_connection { maintenance.rebuild }
      rescue ActiveRecord::LockWaitTimeout => e
        e
      end
      expect(error.join(5)).to be_present
      expect(error.value.cause).to be_a(PG::LockNotAvailable)
    end
    expect(maintenance.verify).to be_empty
  ensure
    error.kill.join if error&.alive?
  end
end

RSpec.describe GlobalSearch::Maintenance, 'concurrent rebuild' do
  self.use_transactional_tests = false
  include_context 'committed Census evidence'
  include SearchLockObservation

  it 'keeps the old snapshot readable and applies an edit waiting behind the rebuild' do
    ready = Queue.new
    worker = nil
    @record.update_columns(occupation: 'Smith')
    ApplicationRecord.transaction do
      maintenance.rebuild
      worker = Thread.new do
        ApplicationRecord.with_connection do |other|
          ready << [other.select_value('SELECT pg_backend_pid()'), maintenance.verify]
          Census1920Record.find(@record.id).update!(occupation: 'Diver')
        end
      end
      pid, differences = ready.pop(timeout: 5) || raise('Concurrent reader did not finish')
      expect(differences.sole).to include('problem' => 'changed', 'example_id' => @record.id)
      wait_for_writer(ApplicationRecord.connection, pid, worker)
    end
    expect(worker.join(5)).to be_present
    expect(@record.reload.occupation).to eq('Diver')
    expect(maintenance.verify).to be_empty
  ensure
    worker.kill.join if worker&.alive?
  end
end
