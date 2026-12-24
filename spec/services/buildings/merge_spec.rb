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
      locality.update_column(:year_street_renumber, 1499)
      address = source.address
      address.update!(house_number: '17', name: 'Mill', prefix: 'E', suffix: 'St')
      target.address.update!(house_number: '117', name: 'Mill', prefix: 'E', suffix: 'St')
      resident = create(:census1910_record, locality:, building: source, street_house_number: '17',
                                           street_name: 'Mill', street_prefix: 'E', street_suffix: 'St')
      audio = Audio.create!(caption: 'Source recording', created_by: create(:user), buildings: [source])
      incoming = split(create(:building, locality:), source, 1911)
      outgoing = split(source, create(:building, locality:), nil)

      expect { run_interaction }.to raise_error(ActiveRecord::RecordInvalid) do |error|
        expect(error.record).to eq(address)
        expect(error.record.errors.of_kind?(:year, :in)).to be(true)
      end
      expect(Building.exists?(source.id)).to be true
      expect(resident.reload.building_id).to eq(source.id)
      expect(address.reload).to have_attributes(building_id: source.id, is_primary: true, year: nil)
      expect(source.reload).to have_attributes(parent: incoming.predecessor, hive_year: 1911)
      expect(outgoing.successor.reload.parent).to eq(source)
      expect(audio.reload.building_ids).to eq([source.id])
      expect(target.reload.audit_logs).to be_empty
    end

    it 'retains both annotations and buildings when the same map layer has different text' do
      overlay = MapOverlay.create!(name: 'Street Atlas')
      source_note = source.annotations.create!(map_overlay: overlay, annotation_text: 'Source text')
      target_note = target.annotations.create!(map_overlay: overlay, annotation_text: 'Target text')

      expect { run_interaction }.to raise_error(Merge::TransitionConflict, /conflicting annotations.*Street Atlas/i)

      expect(source.reload.annotations).to contain_exactly(source_note)
      expect(target.reload.annotations).to contain_exactly(target_note)
      expect(source_note.reload.annotation_text).to eq('Source text')
      expect(target_note.reload.annotation_text).to eq('Target text')
      expect(target.audit_logs).to be_empty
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
        persisted = Building.find(target.id)
        expect(persisted.address.year).to eq(locality.year_street_renumber)
        expect(persisted.addresses.pluck(:house_number)).to contain_exactly('17', '117')
      end
    end
  end
end
