# frozen_string_literal: true

require 'rails_helper'

module Buildings
  RSpec.describe Merge do
    let(:locality) { create(:locality, year_street_renumber: 1915) }
    let(:source) { create(:building, locality:) }
    let(:target) { create(:building, locality:) }

    before do
      PaperTrail.request.whodunnit = create(:user)
    end

    def run_interaction
      described_class.call(source:, target:)
    end

    it 'rolls back transfers and restores the source if address history fails' do
      resident = create(:census1910_record, building: source)
      address = source.address
      incoming = split(create(:building, locality:), source, 1911)
      outgoing = split(source, create(:building, locality:), nil)
      history = instance_double(BuildAddressHistory, perform: false)
      allow(BuildAddressHistory).to receive(:new).with(target).and_return(history)

      expect { run_interaction }.to raise_error(ActiveRecord::RecordNotSaved)
      expect(Building.exists?(source.id)).to be true
      expect(resident.reload.building_id).to eq(source.id)
      expect(address.reload).to have_attributes(building_id: source.id, is_primary: true)
      expect(source.reload).to have_attributes(parent: incoming.predecessor, hive_year: 1911)
      expect(outgoing.successor.reload.parent).to eq(source)
    end

    def split(earlier, later, year)
      later.update!(parent: earlier, hive_year: year)
      later.split_link(earlier)
    end

    it 'preserves both directions of building history and coalesces equivalent links' do
      earlier, later = create_list(:building, 2, locality:)
      split(earlier, source, 1911)
      original = split(earlier, target, 1911)
      forward = split(source, later, nil)
      run_interaction
      expect(target.incoming_history.sole).to eq(original)
      expect(forward.successor.reload).to have_attributes(parent: target, hive_year: nil)
    end

    it 'transfers a split to a survivor that has no predecessor' do
      original = split(create(:building, locality:), source, 1911)
      run_interaction
      expect(target.reload).to have_attributes(parent: original.predecessor, hive_year: 1911)
    end

    it 'transfers a split saved after the source was loaded' do
      stale_source = Building.find(source.id)
      predecessor = create(:building, locality:)
      split(predecessor, source, 1911)

      described_class.call(source: stale_source, target:)

      expect(target.reload).to have_attributes(parent: predecessor, hive_year: 1911)
    end

    it 'moves both sides of a combination when merging duplicate building records' do
      earlier, later = create_list(:building, 2, locality:)
      earlier.update!(combined_into: source, combined_year: 1920)
      source.update!(combined_into: later, combined_year: 1940)

      run_interaction

      expect(earlier.reload).to have_attributes(combined_into: target, combined_year: 1920)
      expect(target.reload).to have_attributes(combined_into: later, combined_year: 1940)
    end

    it 'retains both buildings and their links when dates conflict' do
      earlier = create(:building, locality:)
      split(earlier, source, 1911)
      split(earlier, target, 1920)
      expect { run_interaction }.to raise_error(Merge::TransitionConflict, /conflicting/)
      expect(source.reload.incoming_history.sole.effective_year).to eq(1911)
      expect(target.reload.incoming_history.sole.effective_year).to eq(1920)
    end

    it 'rejects a merge that would turn a historical relationship into a self-link' do
      original = split(source, target, 1910)
      expect { run_interaction }.to raise_error(Merge::TransitionConflict, /different building/)
      expect(original.successor.reload.parent).to eq(source)
    end

    context 'with the basic case' do
      it 'basically works' do
        target_name = target.name
        run_interaction
        expect(target.name).to include(target_name)
        expect(source).to be_destroyed
        expect(target.audit_logs.count).to eq(1)
      end
    end

    context 'with architects' do
      let(:architect) { create(:architect) }

      before do
        source.architects = [architect]
        run_interaction
      end

      it 'transfers architects' do
        expect(target.architects).to include(architect)
      end
    end

    context 'with residents' do
      let(:resident) { create(:census1910_record) }

      before do
        resident.update(building: source)
        run_interaction
      end

      it 'moves the resident from the source building to the target building' do
        expect(target.census1910_records).to include(resident)
      end
    end

    context 'with address history' do
      let(:resident) { create(:census1910_record) }
      let(:resident2) { create(:census1920_record) }

      before do
        resident.update(building: source, street_house_number: '17', street_name: 'Mill', street_prefix: 'E',
                        street_suffix: 'St', city: 'Ithaca')
        resident2.update(building: target, street_house_number: '117', street_name: 'Mill', street_prefix: 'E',
                         street_suffix: 'St', city: 'Ithaca')
        source.addresses.first.update(house_number: '17', name: 'Mill', prefix: 'E', suffix: 'St',
                                      city: 'Ithaca')
        target.addresses.first.update(house_number: '117', name: 'Mill', prefix: 'E', suffix: 'St',
                                      city: 'Ithaca')
        run_interaction
      end

      it 'sets the correct year on the target address' do
        expect(target.address.year).to eq(locality.year_street_renumber)
        expect(target.addresses.length).to eq(2)
      end
    end
  end
end
