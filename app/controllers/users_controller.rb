# frozen_string_literal: true

class UsersController < ApplicationController
  include RestoreSearch

  RECENT_CREATIONS_LIMIT = 15

  layout 'application'

  before_action :authenticate_user!,
                only: %i[show edit update my_stuff]

  before_action :check_administrator_role,
                only: %i[index new create destroy enable disable disable_and_reset resend_invitation]

  rescue_from ActiveRecord::RecordNotFound, with: :bad_record

  def index
    @q = User.includes(:group).ransack(ransack_params)
    @users = @q.result.page(params[:page]).order('email asc')
  end

  def creator_autocomplete
    return head :forbidden unless user_signed_in? && can?(:search_by_creator, Person)

    response.headers['Cache-Control'] = 'no-store'
    term = params[:term].to_s.strip
    numeric_id = term.match?(/\A[0-9]{1,18}\z/)
    return render json: [] unless numeric_id || term.length.between?(2, 100)

    pattern = "%#{User.sanitize_sql_like(term)}%"
    matches = User.where('login ILIKE :pattern OR full_name ILIKE :pattern OR email ILIKE :pattern', pattern:)
    if numeric_id
      by_id = User.where(id: term.to_i)
      matches = term.length == 1 ? by_id : matches.or(by_id)
      matches = matches.in_order_of(:id, [term.to_i], filter: false)
    end
    creators = matches.order(:login, :id).limit(10).pluck(:id, :login, :full_name)
    render json: creators.map { |id, login, full_name| { id:, name: full_name.presence || login, login: } }
  end

  def my_stuff
    return permission_denied unless my_stuff_available?

    sources = []
    sources << Building if creator_search_scope(Building)
    sources << Person if creator_search_scope(Person) && can_people?
    if creator_search_scope(CensusRecord)
      CensusYears.each_visible_to_user(true) { |year| sources << CensusYears.class_for(year) }
    end

    cursor = creation_cursor
    records = sources.flat_map { |source| recent_creations(source, cursor).to_a }
                     .sort_by { |record| [record.created_at, record.id, record.class.table_name] }.reverse
    @recent_creations = records.first(RECENT_CREATIONS_LIMIT)
    if records.size > RECENT_CREATIONS_LIMIT
      last = @recent_creations.last
      @next_creation_cursor = [last.created_at.utc.iso8601(6), last.id, last.class.table_name].join(',')
    end
  end

  def show
    @user = User.find(params[:id]) || current_user
    return unless @user.unconfirmed_email && @user.unconfirmed_email != @user.email

    flash.now[:error] = "You changed your email from #{@user.email} to #{@user.unconfirmed_email}. The change won't take effect until you click on the link in the email we sent you."
  end

  def new
    @user = User.new
    authorize! :create, @user
  end

  def edit
    @html_title = 'Edit User Settings'
    @user = params[:id] ? User.find(params[:id]) : current_user
    authorize! :update, @user
    return unless @user.unconfirmed_email && @user.unconfirmed_email != @user.email

    flash.now[:errors] = "You changed your email from #{@user.email} to #{@user.unconfirmed_email}.The change won't take effect until you click on the link in the email we sent you."
  end

  def create
    authorize! :create, User
    @user = User.invite!(user_params, current_user)
    if @user.persisted? && @user.errors.empty?
      flash[:notice] = "An invitation email has been sent to #{@user.email}."
      redirect_to user_path(@user)
    else
      render_form_with_errors(:new)
    end
  end

  def update
    @user = current_user
    @user = params[:id] ? User.find(params[:id]) : current_user
    authorize! :update, @user
    if @user.update(user_params)
      flash[:notice] = 'User updated'
      redirect_to user_path(@user)
    else
      @html_title = 'Edit User Settings'
      render_form_with_errors(:edit)
    end
  end

  def destroy
    @user = User.find(params[:id])
    if @user.has_role?('administrator')
      flash[:error] = 'Admin users cannot be deleted'
    else
      if @user.destroy
        flash[:notice] = 'User successfully deleted'
      else
        flash[:error] = 'User could not be deleted'
      end
    end
    redirect_to action: 'index'
  rescue PG::ForeignKeyViolation
    flash[:error] = 'Cannot delete error because they have added records, such as building and census records, that we would prefer not to delete or orphan. We suggest you disable the user instead.'
    redirect_to action: 'index'
  end

  def disable_and_reset
    @user = User.find(params[:id])
    if @user.provider?
      flash[:error] = 'Sorry, users from other providers are not able to be reset'
      return redirect_to action: 'show'
    end
    if @user.has_role?('administrator')
      flash[:error] = 'Admins cannot be disabled and reset, sorry'
    else
      generated_password = Devise.friendly_token.first(8)
      @user.password = generated_password
      @user.password_confirmation = generated_password

      if @user.save
        UserMailer.disabled_change_password(@user).deliver_now
        @user.send_reset_password_instructions
        flash[:notice] = 'User changed and an email sent with password reset link'
      else
        flash[:error] = 'Sorry, there was a problem changing this user'
      end
    end

    redirect_to action: 'show'
  end

  def disable
    @user = User.find(params[:id])
    if @user.update(enabled: false)
      flash[:notice] = 'User disabled'
    else
      flash[:error] = 'There was a problem disabling this user.'
    end
    redirect_to action: 'index'
  end

  def enable
    @user = User.find(params[:id])
    if @user.update(enabled: true)
      flash[:notice] = 'User enabled'
    else
      flash[:error] = 'There was a problem enabling this user.'
    end
    redirect_to action: 'index'
  end

  def bad_record
    respond_to do | format |
      format.html do
        flash[:notice] = 'User not found'
        redirect_to root_path
      end
      format.json { render json: {stat: 'not found', items: []}.to_json, status: 404 }
    end
  end

  def mask
    @user = User.find(params[:id])
    authorize! :mask, @user
    impersonate_user(@user)
    flash[:notice] = "You are now impersonating #{@user.name}. Log out to return control."
    redirect_to root_path
  end

  def resend_invitation
    user = User.find params[:id]
    if user.resend_pending_invitation
      user.volunteer_applications.each { |application| application.resolve_submission_flag!(current_user) }
      flash[:notice] = 'Resent the invitation!'
    else
      flash[:error] = 'This user has no pending invitation to resend.'
    end
    redirect_to action: :edit
  end

  private

  def creation_cursor
    time, id, table = params[:before].to_s.split(',', 3)
    return unless time && id && table

    [Time.iso8601(time), Integer(id, 10), table]
  rescue ArgumentError
    nil
  end

  def recent_creations(source, cursor)
    records = source.accessible_by(current_ability).where(created_by_id: current_user.id)
    if Current.locality_id
      records = if source == Person
        records.joins(:localities).where(localities_people: { locality_id: Current.locality_id })
      else
        records.where(locality_id: Current.locality_id)
      end
    end
    if cursor
      time, id, cursor_table = cursor
      table = source.arel_table
      earlier_id = source.table_name < cursor_table ? table[:id].lteq(id) : table[:id].lt(id)
      records = records.where(table[:created_at].lt(time).or(table[:created_at].eq(time).and(earlier_id)))
    end
    records = records.preload(:addresses) if source == Building
    records.order(created_at: :desc, id: :desc).limit(RECENT_CREATIONS_LIMIT + 1)
  end

  def user_params
    params.require(:user).permit(:login, :full_name, :email, :password, :password_confirmation, :user_group_id)
  end

  def ransack_params
    query = params[:q]
    return {} unless query.is_a?(ActionController::Parameters)

    query.permit(:login_cont, :email_cont, :user_group_id_eq, :roles_id_eq, :enabled_true, :s, s: [])
  end
end
