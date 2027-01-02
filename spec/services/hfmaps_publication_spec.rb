# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HfmapsPublication do
  let(:origin) { 'https://maps.historyforge.net' }
  let(:revision) { 'd8e76557a8edddb0780b1b5e' }
  let(:http) { instance_double(Net::HTTP) }
  let(:response) do
    Net::HTTPOK.new('1.1', '200', 'OK').tap { |r| r['MapWarper-Image-Version'] = revision }
  end

  before do
    allow(Net::HTTP).to receive(:start).with('maps.historyforge.net', 443, use_ssl: true,
                                             open_timeout: 5, read_timeout: 15).and_yield(http)
  end

  it 'previews without writing, then publishes only approved revisions and leaves published URLs alone' do
    original = "#{origin}/mosaics/wms/374?request=GetCapabilities&service=WMS&version=1.1.1"
    mosaic = MapOverlay.create!(url: original, active: true)
    map = MapOverlay.create!(url: "#{origin}/maps/wms/22")
    allow(http).to receive(:get).with('/mosaics/wms/374?service=WMS&request=GetCapabilities&version=1.1.1').and_return(response)
    allow(http).to receive(:get).with('/maps/wms/22?service=WMS&request=GetCapabilities&version=1.1.1').and_return(response)
    proposed = described_class.new.preview
    expect(proposed.map(&:replacement)).to contain_exactly(
      "#{origin}/mosaics/tile/374/{z}/{x}/{y}.png?v=#{revision}", "#{origin}/maps/tile/22/{z}/{x}/{y}.png?v=#{revision}"
    )
    expect(mosaic.reload.url).to eq(original)
    described_class.new.publish!(mosaic.id => revision)
    expect(mosaic.reload.url).to eq("#{origin}/mosaics/tile/374/{z}/{x}/{y}.png?v=#{revision}")
    expect(map.reload.url).to eq("#{origin}/maps/wms/22")
    expect { described_class.new.publish!(mosaic.id => revision) }.to raise_error(/no matching public revision/)
  end

  it 'rejects the whole selection if a revision changed or is no longer public' do
    first = MapOverlay.create!(url: "#{origin}/maps/wms/11")
    second = MapOverlay.create!(url: "#{origin}/mosaics/tile/12/{z}/{x}/{y}.png")
    allow(http).to receive(:get).with('/maps/wms/11?service=WMS&request=GetCapabilities&version=1.1.1').and_return(response)
    allow(http).to receive(:get).with('/mosaics/wms/12?service=WMS&request=GetCapabilities&version=1.1.1')
      .and_return(response, Net::HTTPOK.new('1.1', '200', 'OK'))
    ['0' * 24, revision].each do |approval|
      expect { described_class.new.publish!(first.id => revision, second.id => approval) }
        .to raise_error(/no matching public revision/)
      expect(first.reload.url).to eq("#{origin}/maps/wms/11")
      expect(second.reload.url).to eq("#{origin}/mosaics/tile/12/{z}/{x}/{y}.png")
    end
  end

  it 'never contacts custom, third-party or already versioned sources' do
    MapOverlay.create!(url: 'https://maps.historyforge.net.example/maps/wms/3')
    MapOverlay.create!(url: "#{origin}/maps/wms/1", layers_param: 'detail')
    MapOverlay.create!(url: "#{origin}/mosaics/wms/2?style=outline")
    MapOverlay.create!(url: "#{origin}/maps/tile/3/{z}/{x}/{y}.png?v=#{revision}")
    expect(Net::HTTP).not_to receive(:start)
    expect { expect(described_class.new.preview).to be_empty }.to output(/Skipping overlay/).to_stderr
  end
end
