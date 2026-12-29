# frozen_string_literal: true

module CensusRecordsHelper
  # Prototype enabled only by the benchmark and focused specs. An eligible
  # outer miss already passed publication and row authorization. Never share
  # reviewer, matching, locality-specific or cold HEAD output.
  # @yield Renders one section into the current view buffer.
  # @return [void]
  def census_fragment(page, name, &block)
    unless Rails.configuration.x.detail_pages[:benchmark_fragments] == true && @detail_cache&.ready? && page.publish_metadata?
      yield
      return
    end

    entry = @detail_cache.fragment(name)
    html = entry.read
    unless html
      html = capture(&block).to_s
      entry.write(html) if entry.ready?
    end
    safe_concat(html)
  end

  # Keep the resolved asset URL on this view, out of the shared hint definitions.
  # @return [ActiveSupport::SafeBuffer] The image reused by fields with an Unknown example.
  def census_unknown_scribble_tag
    @census_unknown_scribble_tag ||= image_tag('unknown-scribble.png')
  end

  # @param appearance [CensusRecord] A readable appearance from the same census as the matching row.
  # @return [String] The recorded name and context that help distinguish the two rows.
  def same_census_appearance_label(appearance)
    age = appearance.age
    recorded_age = "age #{age}" if age && age >= 0 && age != 999
    details = [appearance.locality&.name, appearance.try(:relation_to_head), recorded_age].compact_blank
    details.empty? ? appearance.name : "#{appearance.name} (#{details.join(', ')})"
  end

  # @param record_class [Class<CensusRecord>] The model for the current census year.
  # @param navigation [Hash, nil] Filters carried from the previous search.
  # @return [String] The filtered grid or the unfiltered year landing page.
  def census_grid_path(record_class, navigation)
    query = navigation || {}
    query = query.except(:results) if query[:summary_rows].blank? && query[:facet].blank?
    return polymorphic_path(record_class) if query.blank?

    census_search_path(**query, jurisdiction: record_class.census_definition.jurisdiction, year: record_class.year)
  end

  def path_to_census_sheet(record)
    query = {
      ward_eq: record.ward,
      page_number_eq: record.page_number,
      page_side_eq: record.page_side
    }
    query.merge!(enum_dist_eq: record.enum_dist) if record.enum_dist_defined?
    census_search_path(jurisdiction: record.census_definition.jurisdiction, year: record.year, s: query)
  end

  def census_card_edit(title: nil, list: nil)
    header = title && content_tag(:div, title, class: 'card-header')

    slider = content_tag :div, list.join('').html_safe, class: 'census-slider vertical'
    wrapped_slider = content_tag :div, slider, class: 'census-slider-wrapper'
    body = content_tag :div, wrapped_slider, class: 'card-body'
    content_tag(:div, header + body, class: 'card mb-3')
  end

  def census_card_show(title: nil, list: nil)
    header = title && content_tag(:div, title, class: 'card-header')
    body = content_tag(
      :ul,
      list.map { |item| content_tag(:li, item, class: 'list-group-item')}.join('').html_safe,
      class: 'list-group list-group-flush'
    )
    content_tag(:div, header + body, class: 'card mb-3')
  end

  def editing_users_for(change_history)
    user_ids = change_history.map(&:whodunnit).compact.map(&:to_i)
    User.includes(:group).where(id: user_ids).each_with_object({}) { |u, o| o[u.id.to_s] = u.group ? "#{u.login} (#{u.group.name})" : u.login }
  end

  def census_form_renderer
    resource_class.census_definition.form_fields
  end

  def translated_label(klass, key)
    Translator.filter(klass, key)
  end

  def translated_option(attribute_name, item)
    Translator.option(attribute_name, item)
  end

  def select_options_for(collection)
    [%w[blank nil]] + collection.zip(collection)
  end

  def yes_no_choices
    [['Left blank', nil], ['Yes', true], ['No', false]]
  end

  def yes_no_na(value)
    if value.nil?
      'blank'
    else
      value ? 'yes' : 'no'
    end
  end

  def is_1900?
    controller.year == 1900
  end

  def is_1910?
    controller.year == 1910
  end

  def is_1920?
    controller.year == 1920
  end

  def is_1930?
    controller.year == 1930
  end

  def is_1940?
    controller.year == 1940
  end

  def is_1950?
    controller.year == 1950
  end

  def aggregate_chart_data(data)
    return data if data.length <= 10

    largest = data.max_by(9, &:last).to_set
    shown, remaining = data.partition { |row| largest.include?(row) }
    shown << ['Remaining categories', remaining.sum(&:last)]
  end

end
