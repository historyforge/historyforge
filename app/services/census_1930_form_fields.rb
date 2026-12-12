# frozen_string_literal: true

class Census1930FormFields < CensusFormFieldConfig
  scope_fields_for 1930
  name_fields

  divider :relation, 'Relation'
  input :relation_to_head

  divider :household_data, 'Household Data'
  input :homemaker, as: :boolean
  input :owned_or_rented, as: :radio_buttons, coded: true
  input :home_value, as: :integer
  input :has_radio, as: :boolean
  input :lives_on_farm, as: :boolean

  divider :personal_description, 'Personal Description'
  input :sex, as: :radio_buttons, coded: true
  input :race, as: :radio_buttons_other, coded: true
  input :age, as: :integer, min: 0, max: 140
  input :age_months, as: :integer, min: 0, max: 12
  input :marital_status, as: :radio_buttons, coded: true
  input :age_married, as: :integer, min: 0, max: 140

  divider :education, 'Education'
  input :attended_school, as: :boolean
  input :can_read_write, as: :boolean

  divider :place_of_birth_citizenship, 'Place of Birth & Citizenship'
  input :pob
  input :pob_father
  input :pob_mother
  input :mother_tongue
  input :foreign_born, as: :boolean, dependents: true
  input :year_immigrated, as: :integer, depends_on: :foreign_born, min: 0
  input :naturalized_alien, as: :radio_buttons, coded: true, min: 0
  input :can_speak_english, as: :boolean

  divider :occupation_industry_and_class_of_worker, 'Occupation, Industry, and Class of Worker'
  input :occupation
  input :industry
  input :occupation_code
  input :worker_class, coded: true, as: :radio_buttons
  input :worked_yesterday, as: :boolean

  divider :more_personal_data, 'More Personal Data'
  input :veteran, as: :boolean
  input :war_fought, as: :radio_buttons_other, coded: true
  input :farm_schedule

  additional_fields
end
