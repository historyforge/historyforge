# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Read-only Census fields', type: :request do
  include CensusPublicationSettings
  include Devise::Test::IntegrationHelpers

  let(:reviewer) { create(:active_user).tap { |user| user.add_role Role.find_by(name: 'reviewer') } }
  let(:person) { create(:person) }

  CensusYears.each do |year|
    it "displays the #{year} Person ID only to reviewers even after warming the field markup" do
      set_census_publication(year, public: true, private: true)
      attributes = { locality: create(:locality), person:, first_name: 'Alice', last_name: 'Brown', family_id: '1',
                     page_number: 1, page_side: 'A', line_number: 1, reviewed_at: Time.current }
      attributes[:post_office] = 'Ithaca' if [1860, 1870].include?(year)
      attributes.merge!(relation_to_head: 'Head', enum_dist: '1') if year >= 1880
      record = create(:"census#{year}_record", **attributes)
      path = polymorphic_path(record)
      selector = ".census#{year}_record_person_id"

      sign_in reviewer
      get path
      expect(response).to have_http_status(:ok)
      row = response.parsed_body.at_css(selector)
      expect(row.at_css('.col-form-label').text).to eq('Person ID')
      expect(row.at_css('.integer').text).to eq(person.id.to_s)
      expect(row.css('input')).to be_empty

      sign_out reviewer
      get path
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.at_css(".census#{year}_record_first_name .string").text).to eq('Alice')
      expect(response.parsed_body.css(selector)).to be_empty
    end
  end
end
