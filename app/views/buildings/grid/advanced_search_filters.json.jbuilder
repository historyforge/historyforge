# frozen_string_literal: true

json.filters do

  localities = Locality.all.map { |item| [item.name, item.id] }
  AttributeBuilder.collection json, :locality_id, klass: Building, collection: localities, query_name: 'locality'
  AttributeBuilder.text       json, :street_address, label: Translator.label(Building, :street_address), query_name: 'address'
  AttributeBuilder.text       json, :street_name, label: 'Street Name', query_name: 'street'
  AttributeBuilder.text       json, :name, label: 'Building Name', query_name: 'name'

  json.city do
    json.type 'text'
    json.label 'Place'
    json.query_name 'place'
    json.scopes do
      json.city_cont 'contains'
      json.city_not_cont 'does not contain'
      json.city_eq 'equals'
    end
    json.sortable 'city'
  end

  building_types = BuildingType.for_select
  AttributeBuilder.collection json, :building_types_id, klass: Building, collection: building_types, query_name: 'building_type'

  construction_materials = ConstructionMaterial.for_select
  AttributeBuilder.collection json, :lining_type_id, klass: Building, collection: construction_materials, query_name: 'lining'
  AttributeBuilder.collection json, :frame_type_id, klass: Building, collection: construction_materials, query_name: 'frame'
  AttributeBuilder.text       json, :block_number, query_name: 'block'
  json.as_of_year do
    json.type 'number'
    json.label 'As of Year'
    json.query_name 'as_of'
    json.scopes do
      json.as_of_year_eq 'equals'
    end
  end

  AttributeBuilder.time       json, :year_earliest, label: 'Year Built', query_name: 'built'
  AttributeBuilder.time       json, :year_latest, label: 'Year Demolished', query_name: 'demolished'
  AttributeBuilder.number     json, :stories
  AttributeBuilder.text       json, :description
  AttributeBuilder.text       json, :annotations

  architects = Architect.order(:name).map { |item| [item.name, item.id] }
  AttributeBuilder.collection json, :architects_id, klass: Architect, collection: architects, query_name: 'architect'

end
