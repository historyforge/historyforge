# frozen_string_literal: true

json.filters do
  json.name do
    json.type 'text'
    json.label 'Name'
    json.query_name 'name'
    json.scopes do
      json.name_fuzzy_matches 'fuzzy matches'
      json.name_cont 'contains exactly'
      json.name_start 'starts with'
      json.name_end 'ends with'
    end
    json.sortable 'name'
  end

  PersonSearch::NAME_PART_FILTERS.each do |field, query_name|
    AttributeBuilder.text json, field.to_sym, query_name:, repeatable: true
  end

  localities = Locality.all.map { |item| [item.name, item.id] }
  AttributeBuilder.collection json, :localities_id, klass: Person, collection: localities, query_name: 'locality'

  AttributeBuilder.enumeration json, Person, :sex
  race_choices = Person.race_choices.map { |code| [Translator.option(:race, code), code] }
  race_choices += [['Left blank', 'blank'], %w[Unknown unknown], ['Other', RaceWriteInFilter::RACE_WRITE_IN_FILTER]]
  AttributeBuilder.collection json, :race, klass: Person, collection: race_choices, columns: 2, sortable: true

  AttributeBuilder.number json, :birth_year, klass: Person
  AttributeBuilder.number json, :death_year, klass: Person
  AttributeBuilder.text json, :pob, query_name: 'pob'

  AttributeBuilder.text json, :description

end
