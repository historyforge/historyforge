# frozen_string_literal: true

require 'rails_helper'

module CensusRecords
  RSpec.describe OnlyOneCensusYear do
    context 'when there are no census records saved yet' do
      subject { described_class.call }
      it { is_expected.to be_truthy }
    end

    context 'when there is only one census with records in it' do
      before { create_list(:census1910_record, 2) }

      subject { described_class.call }
      it { is_expected.to be_truthy }
    end

    context 'when there are multiple censuses going' do
      it 'detects a second populated census in one query without counting its records' do
        create(:census1910_record, reviewed_at: nil)
        create(:census1920_record, reviewed_at: nil)

        queries = []
        observer = ->(*args) do
          sql = args.last.fetch(:sql)
          queries << sql if sql.match?(/\bcensus_\d{4}_records\b/)
        end

        result = ActiveSupport::Notifications.subscribed(observer, 'sql.active_record') { described_class.call }

        expect(result).to be(false)
        expect(queries.sole).not_to match(/\bCOUNT\s*\(/i)
      end
    end
  end
end
