# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CensusRecords::ConfirmPersonMatch do
  self.use_transactional_tests = false

  before do
    @people = []
    @operator = create(:administrator)
    @locality = create(:locality)
    @record = create(:census1910_record, locality: @locality, age: 30,
                                         first_name: 'Lizzie', middle_name: 'June', last_name: 'Chen', sex: 'F')
  end

  after do
    @record&.destroy!
    @people.reverse_each do |person|
      person.destroy!
      AuditLog.where(loggable: person).delete_all
    end
    @locality&.destroy!
    @operator&.destroy!
    Current.reset
  end

  it 'lets the first committed link win and applies its evidence once under real lock contention' do
    winner = create(:person, first_name: 'Elizabeth', last_name: 'Chen', sex: 'F')
    @people << winner
    loser = create(:person, first_name: 'Liza', last_name: 'Chen', sex: 'F')
    @people << loser
    record_id = @record.id
    operator_id = @operator.id
    loser_id = loser.id
    ready = Queue.new
    worker = nil

    PaperTrail.request(whodunnit: operator_id.to_s) do
      Census1910Record.with_connection do |connection|
        connection.transaction do
          winner_pid = connection.select_value('SELECT pg_backend_pid()')
          expect(confirm(@record, winner.id, @operator)).to eq(:linked)

          worker = Thread.new do
            Census1910Record.with_connection do |other_connection|
              # This client sees the committed source row while the first write is open.
              stale_row = Census1910Record.find(record_id)
              ready << [other_connection.select_value('SELECT pg_backend_pid()'), stale_row.person_id]
              confirm(stale_row, loser_id, User.find(operator_id))
            end
          end
          loser_pid, observed_person_id = ready.pop(timeout: 5) || raise('Second database client did not start')
          expect(loser_pid).not_to eq(winner_pid)
          expect(observed_person_id).to be_nil
          wait_for_lock(connection, waiter: loser_pid, blocker: winner_pid, worker:)
          expect(winner.audit_logs).to be_empty
          expect(winner.localities).to be_empty
        end
      end
    end

    expect(worker.join(5)).to be_present
    expect(worker.value).to eq(:already_linked)
    expect(@record.reload.person_id).to eq(winner.id)
    expect(winner.reload.birth_year).to eq(1880)
    expect(winner.localities).to contain_exactly(@locality)
    expect(winner.variant_names.map(&:name)).to eq(['Lizzie June Chen'])
    audit = winner.audit_logs.where('message LIKE ?', 'Connected to 1910 Census Record for %').sole
    expect(audit.user_id).to eq(@operator.id)
    expect(loser.reload).to have_attributes(birth_year: nil, localities: [], variant_names: [], audit_logs: [])
  ensure
    worker.kill.join if worker&.alive?
  end

  def confirm(record, person_id, operator)
    described_class.call(record:, person_id:, ability: Ability.new(operator), from_person: false)
  end

  def wait_for_lock(connection, waiter:, blocker:, worker:)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    loop do
      blockers = connection.select_values("SELECT unnest(pg_blocking_pids(#{Integer(waiter)}))")
      return if blockers.include?(blocker)

      if !worker.alive? || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        raise 'Second Match confirmation did not wait on the first PostgreSQL transaction'
      end
    end
  end
end
