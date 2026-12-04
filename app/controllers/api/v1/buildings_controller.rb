# frozen_string_literal: true

module Api
  module V1
    class BuildingsController < ActionController::API
      include LoadSettings
      include PublicApiRateLimit

      impersonates :user

      before_action :no_store, if: :user_signed_in?

      rescue_from CanCan::AccessDenied, with: :permission_denied

      def show
        building = Building.find_by(id: params[:id])
        return render json: { error: 'not_found' }, status: :not_found unless building

        authorize! :read, building
        evidence = Buildings::LoadEvidence.new(building:, user: current_user, ability: current_ability)
        render json: PublicBuildingSerializer.new(
          building, evidence:, url_options: url_options.except(:_recall), people_visible: people_visible?,
        )
      end

      private

      def people_visible?
        Setting.can_people_public? || (user_signed_in? && Setting.can_people_private?)
      end

      def permission_denied
        render json: { error: 'forbidden' }, status: :forbidden
      end
    end
  end
end
