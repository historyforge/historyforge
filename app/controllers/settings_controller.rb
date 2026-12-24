# frozen_string_literal: true

class SettingsController < ApplicationController
  before_action :check_administrator_role

  def index
    if params[:group_id]
      @group = SettingsGroup.find params[:group_id]
      @settings = @group.settings.editable.order(:name)
      redirect_to settings_path if @settings.empty?
    else
      @groups = SettingsGroup.where(id: Setting.editable.select(:settings_group_id))
    end
  end

  def create
    @group = SettingsGroup.find params[:group_id]
    settings = @group.settings.editable.index_by(&:id)
    params[:settings].each do |key, param|
      settings[key.to_i]&.update value: param[:value]
    end
    redirect_to settings_path(group_id: @group.id)
  end
end
