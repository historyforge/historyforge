# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Rebuilding Census search indexes', type: :request do
  include Devise::Test::IntegrationHelpers

  it 'finds the admin POST from the header and rebuilds every Census year' do
    sign_in create(:administrator)
    get root_path
    action = response.parsed_body.at_css("a[href='#{rebuild_index_path}']")
    expect(action.text).to eq('Rebuild Index')
    expect(action['data-turbo-method']).to eq('post')

    CensusYears.each do |year|
      expect(CensusRecord.for_year(year)).to receive(:rebuild_pg_search_documents).once
    end

    post action['href'], headers: { 'Referer' => root_path }
    expect(response).to redirect_to(root_path)
    expect(flash[:notice]).to eq('Census search indexes rebuilt.')
  end

  it 'denies a non-administrator before starting any index work' do
    sign_in create(:census_taker)
    CensusYears.each do |year|
      expect(CensusRecord.for_year(year)).not_to receive(:rebuild_pg_search_documents)
    end

    post rebuild_index_path
    expect(response).to redirect_to(root_path)
    expect(flash[:error]).to be_present
  end
end
