# frozen_string_literal: true

require 'rails_helper'
require 'rake'

RSpec.shared_context 'search index tasks' do
  let(:connection) { ApplicationRecord.connection }
  let(:source) { 'us_federal_1920' }

  def run_task(action, *args)
    Rake.with_application do
      Rake::Task.define_task(:environment)
      load Rails.root.join('lib/tasks/search.rake')
      Rake::Task["search:#{action}"].invoke(*args)
    end
  end
end

RSpec.describe 'search:verify' do
  include_context 'search index tasks'

  it 'reports drift without changing documents and repairs only the selected scope' do
    missing = create(:census1920_record, reviewed_at: Time.current)
    changed = create(:census1920_record, reviewed_at: Time.current)
    extra = create(:census1920_record, reviewed_at: Time.current)
    other = create(:census1910_record, reviewed_at: Time.current)
    connection.execute("DELETE FROM search_documents WHERE source_type = '#{source}' AND source_id = #{missing.id}")
    changed.update_columns(occupation: 'Diver')
    extra.update_columns(reviewed_at: nil)
    other.update_columns(reviewed_at: nil)

    expect { run_task(:verify, source) }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
      .and output(/changed: 1 .*ID #{changed.id}.*extra: 1 .*ID #{extra.id}.*missing: 1 .*ID #{missing.id}/m).to_stderr
    expect(GlobalSearch::Maintenance.new.verify.size).to eq(4)
    expect { run_task(:rebuild, source) }.to output(/Documents changed: 3/).to_stdout
    expect { run_task(:verify, source) }.to output(/Verified/).to_stdout
    expect(GlobalSearch::Maintenance.new.verify.sole.fetch('source_type')).to eq('us_federal_1910')
    expect { run_task(:rebuild) }.to output(/Documents changed: 1/).to_stdout
    expect { run_task(:verify) }.to output(/Verified/).to_stdout
    expect { run_task(:rebuild) }.to output(/Documents changed: 0/).to_stdout
  end
end

RSpec.describe 'search:rebuild' do
  include_context 'search index tasks'

  it 'preserves both changed and extra documents if a rebuild write fails' do
    record = create(:census1920_record, reviewed_at: Time.current, occupation: 'Teacher')
    extra = create(:census1920_record, reviewed_at: Time.current)
    extra.update_columns(reviewed_at: nil)
    record.update_columns(occupation: 'Diver')
    connection.execute(<<~SQL)
      ALTER TABLE search_documents ADD CONSTRAINT reject_rebuild
      CHECK (NOT (search_vector @@ 'diver'::tsquery))
    SQL
    expect { run_task(:rebuild) }.to raise_error(ActiveRecord::StatementInvalid, /reject_rebuild/)
    expect(GlobalSearch::Maintenance.new.verify.pluck('problem')).to eq(%w[changed extra])
    teachers = connection.select_values(<<~SQL)
      SELECT source_id FROM search_documents WHERE search_vector @@ 'teacher'::tsquery
    SQL
    expect(teachers).to eq([record.id])
  end

  it 'rejects a misspelled source before modifying the index' do
    create(:census1920_record, reviewed_at: Time.current)
    expect { run_task(:rebuild, '1920') }.to raise_error(KeyError)
    expect { run_task(:verify, '1920') }.to raise_error(KeyError)
    expect(GlobalSearch::Maintenance.new.verify).to be_empty
  end
end
