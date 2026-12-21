# frozen_string_literal: true

# Formats Person search results for AgGrid.
class PersonGridTranslator
  SKIP_COLUMNS = %w[name id see_name].freeze

  def initialize(search)
    @search = search
  end

  def column_def
    columns.excluding('id', 'see_name').flat_map do |column|
      config = column_config(column)
      if column == 'name' && search.see_names?
        [config, { headerName: 'See', field: 'see_name', width: 230, sortable: false, resizable: true }]
      else
        [config]
      end
    end
  end

  # @yieldparam id [Integer] The Person ID for the grid's detail link.
  # @return [Enumerator::Lazy] Formatted rows in search order.
  def row_data
    visible_columns = columns.intersection(search.all_fields) - SKIP_COLUMNS
    records.lazy.map do |record|
      fields = People::SearchFields.new(record)
      primary_name = fields.name
      name = fields.matched_name || primary_name
      hash = { name: { name:, reviewed: record.reviewed?, id: record.id } }
      hash[:name][:href] = yield(record.id) if block_given?
      hash[:see_name] = primary_name if name != primary_name

      visible_columns.each do |column|
        if People::SearchFields::CENSUS_COLUMNS.include?(column)
          ids = fields.value(column)
          hash[column] = census_links(column, ids) if ids
        else
          hash[column] = column == 'race' ? record.race_label : fields.value(column)
        end
      end
      hash
    end
  end

  private

  attr_reader :search

  delegate :columns, :entity_class, to: :search

  def records
    search.results
  end

  # @return [Hash, nil] Route data for census appearances in one grid cell.
  def census_links(column, ids)
    ids = ids.compact
    return if ids.empty?

    year = column[-4...].to_i
    routes = Rails.application.routes.url_helpers
    { year:, id: ids, hrefs: ids.map { |id| routes.census_record_path(year:, id:) } }
  end

  def column_config(column)
    options = {
      headerName: Translator.label(entity_class, column),
      field: column,
      resizable: true
    }
    options[:headerName] = 'Actions' if column == 'id'
    options[:headerName] = column[-4...] if /census\d{4}/.match?(column)
    options[:cellRenderer] = 'nameCellRenderer' if column == 'name'
    options[:cellRenderer] = 'censusLinkCellRenderer' if /census\d{4}/.match?(column)
    options[:width] = width_for_column(column)
    options[:sortable] = true unless column == 'view'
    options
  end

  COLUMN_WIDTHS = {
    age: 50,
    sex: 60,
    marital_status: 130,
    id: 60,
    view: 60,
    occupation: 160,
    name: 230,
    description: 250
  }.freeze

  # @param column [String]
  # @return [Integer]
  def width_for_column(column)
    COLUMN_WIDTHS[column.to_sym] || 80
  end
end
