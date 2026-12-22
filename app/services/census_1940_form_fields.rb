# frozen_string_literal: true

class Census1940FormFields < CensusFormFieldConfig
  scope_fields_for 1940

  divider :household_data, 'Household Data'
  input :owned_or_rented,as: :radio_buttons, coded: true
  input :home_value, as: :integer
  input :lives_on_farm, as: :boolean

  name_fields

  divider :relation, 'Relation'
  input :relation_to_head

  divider :personal_description, 'Personal Description'
  input :sex,as: :radio_buttons, coded: true
  input :race,as: :radio_buttons_other, coded: true
  input :age, as: :integer, min: 0, max: 130
  input :age_months, as: :integer, min: 0, max: 12
  input :marital_status,as: :radio_buttons, coded: true

  divider :education, 'Education'
  input :attended_school, as: :boolean
  input :grade_completed, as: :radio_buttons

  divider :place_of_birth_citizenship, 'Place of Birth & Citizenship'
  input :pob
  input :foreign_born, as: :boolean
  input :naturalized_alien, as: :radio_buttons, coded: true

  divider :residence_april_1_1935, 'Residence, April 1, 1935'
  input :residence_1935_town, as: :radio_buttons_other, coded: true, translate_display: false
  input :residence_1935_county
  input :residence_1935_state
  input :residence_1935_farm, as: :boolean

  divider :employment_status, 'For Persons 14 Years Old and Over - Employment Status'
  input :private_work, as: :boolean
  input :institutional_work, as: :boolean
  input :public_work, as: :boolean
  input :seeking_work, as: :boolean
  input :had_job, as: :boolean

  divider :other_employment_status, 'For Persons Answering "No" to the Above Questions'
  input :no_work_reason, as: :radio_buttons, coded: true, translate_display: false

  divider :private_work, 'If "Yes" to Private Work'
  input :private_hours_worked, as: :integer

  divider :public_work_or_seeking_work, 'If "Yes" to Public Work or Seeking Work'
  input :unemployed_weeks, as: :integer, min: 0

  divider :occupation_industry_and_class_of_worker, 'Occupation, Industry, and Class of Worker'
  input :occupation
  input :industry
  input :worker_class, coded: true, as: :radio_buttons
  input :occupation_code
  input :industry_code
  input :worker_class_code
  input :full_time_weeks, as: :integer, min: 0

  divider :income_1939, 'Income in 1939 (12 months ending Dec. 31, 1939)'
  input :wages_or_salary, coded: true, translate_display: false, as: :radio_buttons_other
  input :had_unearned_income, as: :boolean
  input :farm_schedule

  additional_fields

  with_options record_if: ->(record) { record&.supplemental? } do
    divider :supplemental_questions, 'Supplemental Questions', hint: 'The rest of this form pertains to persons whose names appear on the line numbers requiring supplementary question responses.'

    divider :parents_birthplaces_and_mother_tongue, 'Place of Birth of Father/Mother & Mother Tongue'
    input :pob_father, summary: false
    input :pob_mother, summary: false
    input :mother_tongue, summary: false

    divider :veteran, 'Veteran'
    input :veteran, as: :boolean, dependents: true, summary: false
    input :veteran_dead, as: :boolean, dependents: true, summary: false
    input :war_fought,
          as: :radio_buttons_other,
          other_label: 'Ot - Other war or expedition',
          coded: true,
          depends_on: :veteran, summary: false

    divider :social_security, 'Social Security'
    input :soc_sec, as: :boolean, summary: false
    input :deductions, as: :boolean, summary: false
    input :deduction_rate, coded: true, translate_display: false, as: :radio_buttons, summary: false

    divider :usual_employment, 'Usual Employment'
    input :usual_occupation, summary: false
    input :usual_industry, summary: false
    input :usual_worker_class, as: :radio_buttons, coded: true, translate_display: false,
          collection: Census1940Record.worker_class_choices, summary: false
    input :usual_occupation_code, summary: false
    input :usual_industry_code, summary: false
    input :usual_worker_class_code, summary: false

    divider :women, 'Women'
    input :multi_marriage, as: :boolean, summary: false
    input :first_marriage_age, min: 0, summary: false
    input :children_born, min: 0, summary: false
  end
end
