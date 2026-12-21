# frozen_string_literal: true

module Api
  module V1
    # Read-only JSON access to an installation's public census records.
    class CensusRecordsController < ActionController::API
      include LoadSettings
      include PublicApiRateLimit
      include PublicRecordIndex

      impersonates :user

      before_action :no_store, if: :user_signed_in?
      before_action :load_public_access

      # Lists reviewed records from the public corpus, regardless of session privileges.
      def index
        render_record_index(@public_access.scope.preload(:locality), CensusRecordIndexSerializer)
      end

      # Returns the public representation or the same 404 used for missing records.
      def show
        record = @public_access.scope.find_by(id: params[:id])
        return not_found unless record

        render json: PublicCensusRecordSerializer.new(record, url_options: url_options.except(:_recall))
      end

      private

      # Resolves the exact jurisdiction and year before applying installation visibility.
      def load_public_access
        definition = CensusRegistry.for_jurisdiction(params[:jurisdiction], params[:year])
        return not_found unless definition

        @public_access = CensusRecords::PublicAccess.new(definition)
        render json: { error: 'forbidden' }, status: :forbidden unless @public_access.public?
      end

      def not_found
        render json: { error: 'not_found' }, status: :not_found
      end
    end
  end
end
