# frozen_string_literal: true

class Census1920FormFields < CensusFormFieldConfig
  scope_fields_for 1920
  name_fields

  divider :relation, 'Relation'
  input :relation_to_head

  divider :household_data, 'Household Data'
  input :owned_or_rented, as: :radio_buttons, coded: true
  input :mortgage, as: :radio_buttons, coded: true

  divider :personal_description, 'Personal Description'
  input :sex, as: :radio_buttons, coded: true
  input :race, as: :radio_buttons_other, coded: true
  input :age, as: :integer, min: 0, max: 130
  input :age_months, as: :integer, min: 0, max: 12
  input :marital_status, as: :radio_buttons, coded: true

  divider :citizenship, 'Citizenship'
  input :foreign_born, as: :boolean, dependents: true
  input :year_immigrated, as: :integer, depends_on: :foreign_born
  input :naturalized_alien, as: :radio_buttons, coded: true
  input :year_naturalized, as: :integer, depends_on: :foreign_born

  divider :education, 'Education'
  input :attended_school, as: :boolean
  input :can_read, as: :boolean
  input :can_write, as: :boolean

  divider :place_of_birth, 'Place of Birth'
  input :pob
  input :mother_tongue
  input :pob_father
  input :mother_tongue_father
  input :pob_mother
  input :mother_tongue_mother
  input :can_speak_english, as: :boolean

  divider :occupation_industry_and_class_of_worker, 'Occupation, Industry, and Class of Worker'
  input :occupation
  input :industry
  input :employment, as: :radio_buttons, coded: true
  input :farm_schedule
  input :employment_code

  additional_fields
end
