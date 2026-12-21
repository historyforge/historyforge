# frozen_string_literal: true

class Census1860FormFields < CensusFormFieldConfig
  scope_fields_for 1860
  pre_1870_name_fields

  divider :personal_description, 'Personal Description'
  input :age, as: :integer, min: 0, max: 130
  input :age_months, as: :integer, min: 0, max: 12
  input :sex, as: :radio_buttons, coded: true
  input :race, as: :radio_buttons, coded: true
  input :occupation
  input :home_value, as: :integer, source_role: :real_estate_value
  input :personal_value, as: :integer
  input :pob
  input :foreign_born, as: :boolean
  input :just_married, as: :boolean
  input :attended_school, as: :boolean
  input :cannot_read_write, as: :boolean

  divider :physical_and_mental_condition, 'Physical and Mental Condition - Column 14'
  input :deaf_dumb, as: :boolean
  input :blind, as: :boolean
  input :insane, as: :boolean
  input :idiotic, as: :boolean
  input :pauper, as: :boolean
  input :convict, as: :boolean
  input :nature_of_misfortune
  input :year_of_misfortune

  additional_fields
end
