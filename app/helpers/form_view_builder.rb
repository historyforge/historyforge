# frozen_string_literal: true

# We use the Rails form builder system to show the "detail page" view as well.
# This form builder helps format the form correctly and not let any editable
# stuff leak through.
class FormViewBuilder < SimpleForm::FormBuilder
  def initialize(*) #:nodoc:
    super
    @default_options = { readonly: true }
  end

  def editing?
    false
  end

  def viewing?
    true
  end

  # Use Simple Form's input mapping and the Census display formatters without
  # running the editable Bootstrap wrappers on each field.
  # @return [ActiveSupport::SafeBuffer] A read-only Census field and its hint.
  def input(attribute_name, options = {}, &)
    super(attribute_name, options.merge(required: false, wrapper: CensusRecords::ReadOnlyField), &)
  end

  def fields_for(record_name, record_object = nil, fields_options = {}, &block)
    fields_options[:builder] = options[:builder] || FormViewBuilder
    super
  end

  def label(method, text = nil, options = {}, &block)
    @template.content_tag(:div, text, class: 'col-sm-6 col-form-label')
  end

  def hidden_field(method, options = {}); end

  def file_field(method, options = {}); end

  def submit(value=nil, options={}); end

  def format_text(text)
    text =~ /\n/m ? '<br>'.html_safe + @template.simple_format(text) : text
  end

  def content_tag(*args)
    @template.content_tag *args
  end

  def card(options)
    @template.census_card_show **options
  end
end

SimpleForm::FormBuilder.class_eval do
  def card(options)
    @template.census_card_edit **options
  end
end
