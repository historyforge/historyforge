# frozen_string_literal: true

require "rails_helper"

module People
  RSpec.describe Merge do
    let(:user) { create(:user) }
    let(:source) { create(:person, first_name: "Sophie", last_name: "Marsh", description: "source text") }
    let(:target) { create(:person, first_name: "Martha", last_name: "Hart", description: "target text") }
    let!(:source_record) { create(:census1910_record, person: source) }
    # Note: target_record is created before merge, so its after_commit callback may run
    # after the merge transaction commits, creating an audit log during the merge
    let!(:target_record) { create(:census1920_record, person: target) }

    before do
      PaperTrail.request.whodunnit = user
    end

    it "merges successfully" do
      source_name = source.name

      described_class.call(source:, target:)

      expect(source).to be_destroyed
      expect(target.names.map(&:name)).to include(source_name)
      expect(target.names.where(is_primary: true).sole.name).to eq(target.name)
      expect(target.census1910_records).to include(source_record)
      expect(target.census1920_records).to include(target_record)
      expect(target.description).to include("target text")
      expect(target.description).to include("source text")

      expect(target.audit_logs.pluck(:message)).to include(
        match(/Merged #\d+/),
        match(/Connected to 1910 Census Record/),
        "Name variant added: \"#{source_name}\"",
        match(/Connected to 1920 Census Record/)
      )
    end

    it "preserves distinct spellings and retains the target's existing matching rows" do
      source.update!(first_name: target.first_name, last_name: target.last_name, middle_name: "Else")
      name = { first_name: "Ada", last_name: "Jones" }
      source.names.create!(**name, middle_name: "Louise")
      target.names.create!(**name, middle_name: "May")
      source.names.create!(first_name: "Adah", last_name: "Jones", name_prefix: "Dr", name_suffix: "Jr")
      preferred = target.names.find_by!(first_name: target.first_name, last_name: target.last_name)

      described_class.call(source:, target:)

      expect(target.names.where(name).sole.middle_name).to eq("May")
      expect(target.names.where(first_name: target.first_name, last_name: target.last_name).sole).to eq(preferred)
      expect(target.variant_names.map(&:name)).to include("Dr Adah Jones Jr")
    end

    it "recalculates the target's estimated birth year from both people's census records" do
      source_record.update!(age: 30)
      target_record.update!(age: 36)
      expect(source.reload.birth_year).to eq(1880)
      expect(target.reload.birth_year).to eq(1884)

      described_class.call(source:, target:)

      expect(target.reload).to have_attributes(birth_year: 1882, is_birth_year_estimated: true)
    end

    it "rejects a self-merge of two instances of the same person without writing" do
      same_person = Person.find(source.id)
      expect do
        described_class.call(source:, target: same_person)
      end.to raise_error(People::Merge::SamePerson, "Choose two different people to merge.")

      expect(source.reload.description).to eq("source text")
      expect(source_record.reload.person_id).to eq(source.id)
      expect(source.audit_logs.pluck(:message)).not_to include(match(/Merged #\d+/))
    end

    it "retains source-only, target-only, and shared localities exactly once without census evidence" do
      source_only = create(:locality)
      target_only = create(:locality)
      shared = create(:locality)
      source.localities << [source_only, shared]
      target.localities << [target_only, shared]

      described_class.call(source:, target:)

      expect(Person.exists?(source.id)).to be(false)
      expect(target.reload.locality_ids).to contain_exactly(
        source_record.locality_id, target_record.locality_id, source_only.id, target_only.id, shared.id
      )
    end

    it "merges current descriptions and localities when the source and target instances are stale" do
      source.localities.load
      target.localities.load
      source_locality = create(:locality)
      target_locality = create(:locality)
      current_source = Person.find(source.id)
      current_target = Person.find(target.id)
      current_source.update!(description: "current source text")
      current_target.update!(description: "current target text")
      current_source.localities << source_locality
      current_target.localities << target_locality

      described_class.call(source:, target:)

      expect(target.reload.description).to eq("current target text\n\ncurrent source text")
      expect(target.locality_ids).to include(source_locality.id, target_locality.id)
    end

    it "keeps the target death year and its exact status when both people have a year" do
      source.update!(death_year: 1941, is_death_year_estimated: true)
      target.update!(death_year: 1940, is_death_year_estimated: false)

      described_class.call(source:, target:)

      expect(target.reload).to have_attributes(death_year: 1940, is_death_year_estimated: false)
    end

    it "keeps an exact target birthplace when the source birthplace is estimated" do
      source_record.update!(pob: "Pennsylvania")
      source.reload.update!(pob: "Pennsylvania", is_pob_estimated: true)
      target.reload.update!(pob: "New York", is_pob_estimated: false)

      described_class.call(source:, target:)

      expect(target.reload).to have_attributes(pob: "New York", is_pob_estimated: false)
    end

    it "keeps an estimated target birthplace when the source birthplace is exact" do
      target_record.update!(pob: "New York")
      source.reload.update!(pob: "Pennsylvania", is_pob_estimated: false)
      target.reload.update!(pob: "New York", is_pob_estimated: true)

      described_class.call(source:, target:)

      expect(target.reload).to have_attributes(pob: "New York", is_pob_estimated: true)
    end

    [false, true].each do |estimated|
      it "copies the source birthplace and estimated flag (#{estimated}) when the target has no birthplace" do
        source_record.update!(pob: "Pennsylvania")
        source.reload.update!(pob: "Pennsylvania", is_pob_estimated: estimated)
        target.reload.update!(pob: nil, is_pob_estimated: !estimated)
        expect(source.reload).to have_attributes(pob: "Pennsylvania", is_pob_estimated: estimated)
        expect(target.reload).to have_attributes(pob: nil, is_pob_estimated: !estimated)

        described_class.call(source:, target:)

        expect(target.reload).to have_attributes(pob: "Pennsylvania", is_pob_estimated: estimated)
      end
    end

    it "keeps the target's exact birth year when the source is estimated" do
      source.update!(birth_year: 1881, is_birth_year_estimated: true)
      target.update!(birth_year: 1880, is_birth_year_estimated: false)

      described_class.call(source:, target:)

      expect(target.reload).to have_attributes(birth_year: 1880, is_birth_year_estimated: false)
    end

    it "copies exact birth and death years over estimates on the target" do
      source.update!(birth_year: 1880, is_birth_year_estimated: false,
                     death_year: 1940, is_death_year_estimated: false)
      target.update!(birth_year: 1881, is_birth_year_estimated: true,
                     death_year: 1941, is_death_year_estimated: true)

      described_class.call(source:, target:)

      expect(target.reload).to have_attributes(birth_year: 1880, is_birth_year_estimated: false,
                                               death_year: 1940, is_death_year_estimated: false)
    end

    [false, true].each do |estimated|
      it "copies the source death year and estimated flag (#{estimated}) when the target has no year" do
        source.update!(death_year: 1940, is_death_year_estimated: estimated)
        target.update!(is_death_year_estimated: !estimated)

        described_class.call(source:, target:)

        expect(target.reload).to have_attributes(death_year: 1940, is_death_year_estimated: estimated)
      end
    end

    it "rolls back transferred records and changes if the source cannot be deleted" do
      allow(source).to receive(:destroy).and_return(false)

      expect { described_class.call(source:, target:) }.to raise_error(ActiveRecord::RecordNotDestroyed)
      expect(Person.exists?(source.id)).to be true
      expect(source_record.reload.person_id).to eq(source.id)
      expect(target.reload.description).to eq("target text")
      expect(target.audit_logs.pluck(:message)).not_to include(match(/Merged #\d+/))
    end

    context "with narratives" do
      let(:source_narrative) do
        narrative = build(:narrative, created_by: user)
        narrative.story = "Source narrative story"
        narrative.sources = "Source narrative sources"
        narrative.save!
        source.reload.narratives << narrative
        narrative
      end
      let(:target_narrative) do
        narrative = build(:narrative, created_by: user)
        narrative.story = "Target narrative story"
        narrative.sources = "Target narrative sources"
        narrative.save!
        target.reload.narratives << narrative
        narrative
      end

      before do
        source_narrative
        target_narrative
        PaperTrail.request.whodunnit = user
        described_class.call(source:, target:)
      end

      it "moves narratives from source to target" do
        expect(target.narratives).to include(source_narrative)
        expect(target.narratives).to include(target_narrative)
        expect(target.narratives.count).to eq(2)
      end

      it "does not create duplicate associations" do
        expect(target.narratives.where(id: source_narrative.id).count).to eq(1)
      end
    end

    context "with audios" do
      let(:source_audio) do
        audio = create(:audio, created_by: user)
        source.reload.audios << audio
        audio
      end
      let(:target_audio) do
        audio = create(:audio, created_by: user)
        target.reload.audios << audio
        audio
      end

      before do
        source_audio
        target_audio
        PaperTrail.request.whodunnit = user
        described_class.call(source:, target:)
      end

      it "moves audios from source to target" do
        expect(target.audios).to include(source_audio)
        expect(target.audios).to include(target_audio)
        expect(target.audios.count).to eq(2)
      end

      it "does not create duplicate associations" do
        expect(target.audios.where(id: source_audio.id).count).to eq(1)
      end
    end

    context "with videos" do
      let(:source_video) do
        video = create(:video, created_by: user)
        source.reload.videos << video
        video
      end
      let(:target_video) do
        video = create(:video, created_by: user)
        target.reload.videos << video
        video
      end

      before do
        source_video
        target_video
        PaperTrail.request.whodunnit = user
        described_class.call(source:, target:)
      end

      it "moves videos from source to target" do
        expect(target.videos).to include(source_video)
        expect(target.videos).to include(target_video)
        expect(target.videos.count).to eq(2)
      end

      it "does not create duplicate associations" do
        expect(target.videos.where(id: source_video.id).count).to eq(1)
      end
    end
  end
end
