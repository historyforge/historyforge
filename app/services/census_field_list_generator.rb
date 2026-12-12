# frozen_string_literal: true

# Lists the columns available in census search results.
class CensusFieldListGenerator
  def self.generate(config)
    new(config).render
  end

  def initialize(config)
    @config = config
    @klass = config.census_record_class
    @fields = []
  end

  def render
    output_header_fields
    config.each_search_detail_field { |field, _options| @fields << field.to_s }
    output_footer_fields
    @fields
  end

  private

  attr_reader :klass, :config

  def output_header_fields
    @fields.concat %w[locality_id name first_name middle_name last_name census_scope page_number]
    @fields << 'page_side' if config.inputs.key?(:page_side)
    @fields.concat %w[line_number county city]
    @fields << 'post_office' if config.inputs.key?(:post_office)
    # Ward stays available in saved 1950 column selections.
    @fields << 'ward' if config.inputs.key?(:ward) || klass.year == 1950
    @fields << 'enum_dist' if config.inputs.key?(:enum_dist)
    @fields.concat %w[street_address]
    if config.inputs.key?(:institution_name)
      @fields.concat %w[institution_name institution_type]
    else
      @fields << 'institution'
    end
    @fields << 'dwelling_number' if config.inputs.key?(:dwelling_number)
    @fields << 'family_id'
  end

  def output_footer_fields
    @fields.concat %w[street_house_number street_prefix street_name street_suffix latitude longitude]
  end
end
