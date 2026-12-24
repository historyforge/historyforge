# frozen_string_literal: true

require 'rails_helper'

module Buildings
  RSpec.describe Geocode do
    let(:locality) { create(:locality, latitude: 42.4430, longitude: -76.5000) }

    let(:building) { create(:building, locality:, lat: nil, lon: nil) }

    describe 'saving a new building' do
      before { allow(Rails.env).to receive(:test?).and_return(false) }

      def stub_lookup(latitude:, longitude:)
        lookup = Geocoder::Lookup.get(:google)
        allow(lookup).to receive(:fetch_data) do |query|
          expect(query.text).to eq('10 Coddington Rd Ithaca')
          {
            'status' => 'OK',
            'results' => [{ 'geometry' => { 'location' => { 'lat' => latitude, 'lng' => longitude } } }],
          }
        end
        lookup
      end

      def save_with_lookup(latitude:, longitude:)
        lookup = stub_lookup(latitude:, longitude:)
        address = build(:address, house_number: '10', prefix: nil, name: 'Coddington', suffix: 'Rd', city: 'Ithaca')
        building = create(:building, locality:, addresses: [address], lat: nil, lon: nil)
        expect(lookup).to have_received(:fetch_data).once
        building.reload
      end

      it 'persists provider coordinates within 50 kilometers of the locality center' do
        building = save_with_lookup(latitude: 42.543, longitude: -76.49)

        expect(building).to have_attributes(lat: 42.543, lon: -76.49)
      end

      it 'persists the locality center when a provider point is about 61 kilometers away' do
        building = save_with_lookup(latitude: 42.993, longitude: -76.49)

        expect(building).to have_attributes(lat: locality.latitude, lon: locality.longitude)
      end

      context 'when an import creates the building from a census address' do
        let(:record) do
          Census1900Record.new(locality:, street_house_number: '10', street_name: 'Coddington',
                               street_suffix: 'Rd', city: 'Ithaca')
        end

        [[42.449, -76.505], [0, 0]].each do |latitude, longitude|
          it "preserves an imported coordinate pair at #{latitude}, #{longitude}" do
            lookup = stub_lookup(latitude: 42.543, longitude: -76.49)

            building = BuildingFromAddress.new(record, latitude: latitude.to_s, longitude: longitude.to_s).perform

            expect(building.reload).to have_attributes(lat: latitude, lon: longitude)
            expect(lookup).not_to have_received(:fetch_data)
          end
        end

        it 'geocodes the building when the import supplies no coordinates' do
          lookup = stub_lookup(latitude: 42.543, longitude: -76.49)

          building = BuildingFromAddress.new(record).perform

          expect(lookup).to have_received(:fetch_data).once
          expect(building.reload).to have_attributes(lat: 42.543, lon: -76.49)
        end

        [
          ['garbage', '0', 'latitude'],
          ['NaN', '0', 'latitude'],
          ['91', '0', 'latitude'],
          ['0', '181', 'longitude'],
        ].each do |latitude, longitude, axis|
          it "rejects invalid import #{axis} #{axis == 'latitude' ? latitude : longitude}" do
            lookup = stub_lookup(latitude: 42.543, longitude: -76.49)

            expect do
              BuildingFromAddress.new(record, latitude:, longitude:).perform
            end.to raise_error(ArgumentError, /Invalid import #{axis}/)
            expect(lookup).not_to have_received(:fetch_data)
          end
        end
      end
    end

    describe '#call' do
      before { allow_any_instance_of(Building).to receive(:do_the_geocode) }

      context 'when in test environment' do
        it 'returns early without geocoding' do
          expect(building).not_to receive(:geocode)
          described_class.call(building:)
        end
      end

      context 'when not in test environment' do
        before do
          allow(Rails.env).to receive(:test?).and_return(false)
        end

        context 'when geocoding succeeds' do
          context 'when geocoded location is within 50km of locality center' do
            before do
              allow(building).to receive(:geocode) do
                building.lat = 42.4430
                building.lon = -76.5000
                true
              end
              described_class.call(building:)
            end

            it 'keeps the geocoded coordinates' do
              expect(building.lat).to eq(42.4430)
              expect(building.lon).to eq(-76.5000)
            end
          end

          context 'when geocoded location is more than 50km from locality center' do
            before do
              allow(building).to receive(:geocode) do
                # Set geocoded coordinates far away (approximately 100km away)
                building.lat = 42.4430 + 0.9 # ~100km north
                building.lon = -76.5000
                true
              end
              described_class.call(building:)
            end

            it 'replaces coordinates with locality center' do
              expect(building.lat).to eq(locality.latitude)
              expect(building.lon).to eq(locality.longitude)
            end
          end

          context 'when building has no locality' do
            # Since buildings require a locality, we'll test the nil check by stubbing locality to return nil
            let(:default_lat) { 42.4418353 }
            let(:default_lon) { -76.4987984 }

            before do
              allow(building).to receive(:locality).and_return(nil)
              allow(AppConfig).to receive(:[]).and_call_original
              allow(AppConfig).to receive(:[]).with(:latitude).and_return(default_lat)
              allow(AppConfig).to receive(:[]).with(:longitude).and_return(default_lon)
            end

            context 'when geocoded location is within 50km of default center' do
              before do
                allow(building).to receive(:geocode) do
                  building.lat = default_lat
                  building.lon = default_lon
                  true
                end
                described_class.call(building:)
              end

              it 'keeps the geocoded coordinates' do
                expect(building.lat).to eq(default_lat)
                expect(building.lon).to eq(default_lon)
              end
            end

            context 'when geocoded location is more than 50km from default center' do
              before do
                allow(building).to receive(:geocode) do
                  # Set geocoded coordinates far away (approximately 100km away)
                  building.lat = default_lat + 0.9 # ~100km north
                  building.lon = default_lon
                  true
                end
                described_class.call(building:)
              end

              it 'replaces coordinates with default center' do
                expect(building.lat).to eq(default_lat)
                expect(building.lon).to eq(default_lon)
              end
            end

            context 'when default center is not configured' do
              before do
                allow(AppConfig).to receive(:[]).with(:latitude).and_return(nil)
                allow(AppConfig).to receive(:[]).with(:longitude).and_return(nil)
                allow(building).to receive(:geocode) do
                  building.lat = 42.4430
                  building.lon = -76.5000
                  true
                end
                described_class.call(building:)
              end

              it 'skips validation and keeps the geocoded coordinates' do
                expect(building.lat).to eq(42.4430)
                expect(building.lon).to eq(-76.5000)
              end
            end
          end

          context 'when locality has no coordinates' do
            let(:locality) { create(:locality, latitude: nil, longitude: nil) }
            let(:default_lat) { 42.4418353 }
            let(:default_lon) { -76.4987984 }

            before do
              allow(AppConfig).to receive(:[]).and_call_original
              allow(AppConfig).to receive(:[]).with(:latitude).and_return(default_lat)
              allow(AppConfig).to receive(:[]).with(:longitude).and_return(default_lon)
            end

            context 'when geocoded location is within 50km of default center' do
              before do
                allow(building).to receive(:geocode) do
                  building.lat = default_lat
                  building.lon = default_lon
                  true
                end
                described_class.call(building:)
              end

              it 'keeps the geocoded coordinates' do
                expect(building.lat).to eq(default_lat)
                expect(building.lon).to eq(default_lon)
              end
            end

            context 'when geocoded location is more than 50km from default center' do
              before do
                allow(building).to receive(:geocode) do
                  # Set geocoded coordinates far away (approximately 100km away)
                  building.lat = default_lat + 0.9 # ~100km north
                  building.lon = default_lon
                  true
                end
                described_class.call(building:)
              end

              it 'replaces coordinates with default center' do
                expect(building.lat).to eq(default_lat)
                expect(building.lon).to eq(default_lon)
              end
            end

            context 'when default center is not configured' do
              before do
                allow(AppConfig).to receive(:[]).with(:latitude).and_return(nil)
                allow(AppConfig).to receive(:[]).with(:longitude).and_return(nil)
                allow(building).to receive(:geocode) do
                  building.lat = 42.4430
                  building.lon = -76.5000
                  true
                end
                described_class.call(building:)
              end

              it 'skips validation and keeps the geocoded coordinates' do
                expect(building.lat).to eq(42.4430)
                expect(building.lon).to eq(-76.5000)
              end
            end
          end

          context 'when geocoding returns no coordinates' do
            before do
              allow(building).to receive(:geocode) do
                building.lat = nil
                building.lon = nil
                true
              end
              described_class.call(building:)
            end

            it 'does not modify coordinates' do
              expect(building.lat).to be_nil
              expect(building.lon).to be_nil
            end
          end
        end

        context 'when geocoding fails with network error' do
          before do
            allow(building).to receive(:geocode).and_raise(Errno::ENETUNREACH)
          end

          it 'handles the error gracefully' do
            expect { described_class.call(building:) }.not_to raise_error
          end
        end
      end
    end
  end
end

