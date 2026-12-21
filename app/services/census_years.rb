# frozen_string_literal: true

# Compatibility interface for the original US federal censuses. Use
# CensusRegistry for census identity across jurisdictions.
module CensusYears
  FEDERAL_DEFINITIONS = CensusRegistry.all.select do |definition|
    definition.jurisdiction == CensusRegistry::FEDERAL_JURISDICTION
  end.freeze
  private_constant :FEDERAL_DEFINITIONS

  YEARS = FEDERAL_DEFINITIONS.map(&:year).freeze
  YEARS_IN_WORDS = FEDERAL_DEFINITIONS.map(&:year_in_words).freeze
  YEAR_CLASSES = FEDERAL_DEFINITIONS.to_h { |definition| [definition.year, definition.model] }.freeze

  # @param year [Integer, String] The legacy year, coerced with to_i.
  # @return [Class<CensusRecord>, nil] The original federal model for the year.
  def self.class_for(year)
    YEAR_CLASSES[year.to_i]
  end

  # @param year [Integer, String] The legacy census year.
  # @return [Class<CensusFormFieldConfig>, nil] The original federal form configuration.
  def self.form_fields_for(year)
    CensusRegistry.for_jurisdiction(CensusRegistry::FEDERAL_JURISDICTION, year)&.form_fields
  end

  def self.each
    YEARS.each_with_index do |year, index|
      words = YEARS_IN_WORDS[index]
      yield year, words
    end
  end

  def each_class
    YEARS.each do |year|
      yield class_for(year)
    end
  end

  def self.map(&block)
    YEARS.map(&block)
  end

  def self.sum(&block)
    YEARS.map(&block).reduce(&:+)
  end

  def self.to_words(year)
    YEARS_IN_WORDS[YEARS.index(year)]
  end

  # @param user [User, nil] A signed-in user, or nil for public visibility.
  # @return [Array<Integer>] Enabled federal years. Record-level permissions are checked separately.
  def self.visible_to_user(user)
    YEARS.select { |year| Setting.can_view_public?(year) || (user && Setting.can_view_private?(year)) }
  end

  def self.each_visible_to_user(user, &block)
    visible_to_user(user).each(&block)
  end

  def self.lte(year)
    YEARS.select { |y| y <= year }
  end

  def self.gt(year)
    YEARS.select { |y| y > year }
  end
end
