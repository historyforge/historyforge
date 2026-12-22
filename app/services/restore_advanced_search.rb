# frozen_string_literal: true

# Stores the last search and column preferences in the existing per-grid entry.
class RestoreAdvancedSearch
  SEARCH_KEYS = %i[s scope sort g].freeze

  # @param filters [Array<Symbol>] Optional grid-specific criteria in addition to the common search keys.
  # @return [Hash, nil] Redirect options when restoring or clearing a search.
  def self.call(params:, user:, session:, search_key:, action:, filters: [])
    new(user:, session:, search_key:).restore(params:, action:, filters:)
  end

  def self.columns(user:, session:, search_key:)
    new(user:, session:, search_key:).columns
  end

  def self.update_columns(fields:, user:, session:, search_key:)
    new(user:, session:, search_key:).update_columns(fields)
  end

  def initialize(user:, session:, search_key:)
    @user = user
    @session = session
    @search_key = search_key
  end

  def restore(params:, action:, filters: [])
    if params[:reset]
      write { |stored| stored.slice(:f) }
      return { action: }
    end
    return if params[:results] == '1'

    criteria = search_criteria(params, filters)
    if criteria.present?
      write { |stored| stored.slice(:f).merge(criteria) }
    elsif !params.key?(:f)
      saved = search_criteria(read, filters)
      return saved.symbolize_keys.merge(action:) if saved.present?
    end
    nil
  end

  def columns
    fields = read[:f]
    fields = fields.values if fields.is_a?(Hash)
    Array(fields).grep(String).compact_blank.presence
  end

  def update_columns(fields)
    write do |stored|
      stored.delete(:f)
      stored[:f] = fields if fields.present?
      stored
    end
  end

  private

  def search_criteria(params, filters)
    criteria = params.with_indifferent_access.slice(*SEARCH_KEYS, *filters).compact_blank
    criteria.delete(:scope) if criteria[:scope] == 'on'
    criteria
  end

  def read
    stored = if @user
               @user.search_params.find_by(model: @search_key)&.params
             else
               @session[:searches]&.dig(@search_key)
             end
    (stored || {}).with_indifferent_access
  end

  def write
    if @user
      @user.with_lock do
        entry = @user.search_params.find_or_initialize_by(model: @search_key)
        updated = yield((entry.params || {}).with_indifferent_access)
        if updated.present?
          entry.update!(params: updated)
        elsif entry.persisted?
          entry.destroy!
        end
      end
    else
      searches = @session[:searches] ||= {}
      updated = yield(read)
      if updated.present?
        searches[@search_key] = updated
      else
        searches.delete(@search_key)
      end
    end
  end
end
