# frozen_string_literal: true

module ApplicationHelper
  # @return [ActiveSupport::SafeBuffer] Navigation for this request. Only the
  # anonymous detail layout defers all visitor state to the lazy locality picker.
  def application_header
    locals = {
      localities: LocalityPicker.entries,
      years: CensusYears.visible_to_user(current_user),
      document_title: AppConfig[:document_page_title] || 'Resources & Credits'
    }
    return render('layouts/header', locals) unless @public_detail_document

    DetailPages::PublicHeader.fetch(request:, **locals) { render('layouts/header', locals) }
  end

  def browser_title
    title = @browser_title || page_title
    "#{title ? "#{title} | " : nil}#{Rails.application.name}"
  end

  def set_browser_title(value)
    @browser_title = value
  end

  def set_page_title(title)
    @page_title = title
  end

  def page_title
    @page_title
  end

  def guest_user?
    !current_user
  end

  def alert_message(level, message)
    content_tag(:div, class: "alert alert-#{level}") do
      content_tag(:span, message, class: 'alert-text') + content_tag(:div, '&times;'.html_safe, class: 'closer')
    end
  end

  # @return [ActiveSupport::SafeBuffer, nil] first available notice, application error, or Devise alert
  def flash_messages
    if flash[:notice].present?
      alert_message 'success', flash[:notice]
    elsif flash[:error].present?
      alert_message 'danger', flash[:error]
    elsif flash[:alert].present?
      alert_message 'danger', flash[:alert]
    end
  end

  def admin_authorized?
    can?(:manage, User)
  end

  # Loads the configured production analytics tag outside of sign-in.
  # A valid GA4 measurement ID takes precedence over the legacy analytics setting.
  # Turbo reloads when the tag is added or removed so scripts from the previous page
  # cannot keep running on the sign-in form.
  # @return [ActiveSupport::SafeBuffer, nil] tag bootstrap script, if enabled for this page
  def google_analytics_tag
    return unless Rails.env.production?
    return if controller_path == 'users/sessions'

    measurement_id = ENV['GA4_MEASUREMENT_ID'].to_s[/\AG-[A-Z0-9]+\z/]
    legacy_id = AppConfig[:google_analytics] if !measurement_id && ENV['GOOGLE_ANALYTICS']
    return if measurement_id.nil? && legacy_id.blank?

    render 'layouts/google_analytics', legacy_id:, measurement_id:
  end

  # Renders form using readonly, display-friendly view.
  def view_for(record, options = {}, &)
    raise ArgumentError, 'Missing block' unless block_given?

    html_options = options[:html] ||= {}
    html_options[:class] = (html_options[:class] || '').strip << ' readonly-form'

    case record
    when String, Symbol
      object_name = record
      object      = nil
    else
      object      = record.is_a?(Array) ? record.last : record
      object_name = model_name_from_record_or_class(object).param_key
    end
    builder = FormViewBuilder.new(object_name, object, self, options)
    output  = capture(builder, &)

    content_tag(:div, html_options) { output }
  end

  def message_for_item(message, item = nil)
    if item.is_a?(Array)
      raw message % link_to(*item)
    else
      message % item
    end
  end

  def yes_or_no(value)
    value ? 'Yes' : '' # 'No'
  end

  def error_messages_for(*objects)
    options = objects.extract_options!
    options[:header_message] ||= I18n.t(:"activerecord.errors.header", default: 'Invalid Fields')
    options[:message] ||= I18n.t(:"activerecord.errors.message", default: 'Correct the following errors and try again.')
    messages = objects.compact.map { |o| o.errors.full_messages }.flatten
    return if messages.empty?

    content_tag(:div, class: 'error_messages') do
      list_items = messages.map { |msg| content_tag(:li, msg) }
      content_tag(:h2, options[:header_message]) + content_tag(:p, options[:message]) + content_tag(:ul, list_items.join.html_safe)
    end
  end

  def picture_tag(photo: nil, style: 'quarter', img_class: 'img-thumb')
    render 'shared/picture', id: photo.id, style: style, alt_text: photo.caption, img_class: img_class
  end

  def checkbox_button(label, attr, checked)
    render 'shared/checkbox_button',
           attr: attr,
           label_text: label,
           checked: checked
  end

  def table(attrs={}, &)
    attrs['data-sortable'] = true if attrs.delete(:sortable)
    content_tag :table, capture(&), attrs.merge(class: 'table table-striped table-condensed table-responsive')
  end

  def link_to_building(building)
    return 'Unhoused' if building.blank?

    link_to(building.name, building)
    #link_to(building.street_address.gsub("\n", '<br />').html_safe, building)
  end

  def birthday(record)
    return record.birth_year || 'unknown' if record.birth_month.blank?

    "#{Date::MONTHNAMES[record.birth_month]} #{record.birth_year}"
  end

  def page_entries_info(collection, entry_name: nil)
    entry_name = if entry_name
                   entry_name.pluralize(collection.size, I18n.locale)
                 else
                   collection.entry_name(count: collection.size).downcase
                 end

    if collection.total_pages < 2
      t('helpers.page_entries_info.one_page.display_entries', entry_name: entry_name, count: collection.total_count)
    else
      from = collection.offset_value + 1
      to   = collection.offset_value + (collection.respond_to?(:records) ? collection.records : collection.to_a).size
      total = ActiveSupport::NumberHelper::NumberToDelimitedConverter.convert(collection.total_count, delimiter: ',')
      t('helpers.page_entries_info.more_pages.display_entries', entry_name: entry_name, first: from, last: to, total:)
    end.html_safe
  end

  # Returns the sanitized app name for use as Google Maps API channel parameter
  # Delegates to AppConfig.google_maps_channel for precalculated value
  def google_maps_channel
    AppConfig.google_maps_channel
  end
end

SimpleForm::FormBuilder.class_eval do
  def editing?
    true
  end

  def viewing?
    false
  end
end
