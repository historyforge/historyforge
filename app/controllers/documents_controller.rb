# frozen_string_literal: true

class DocumentsController < ApplicationController
  include ActiveStorage::SetCurrent
  include MultipartUploads
  include Moveable
  include FastMemoize

  before_action :no_store, only: %i[index show]

  def index
    authorize! :read, Document
    if AppConfig[:document_category_page]
      if params[:document_category_id]
        @documents = collection
      else
        @categories = DocumentCategory
                        .order(:position)
                        .joins(:documents)
                        .merge(visible_documents)
                        .group('document_categories.id')
                        .select('document_categories.*, COUNT(documents.id) AS documents_count')
      end
    else
      @documents = collection.group_by(&:document_category_id)
      @categories = DocumentCategory.order(:position)
    end
  end

  # Resolve the current attachment on each visit. Only the configured storage
  # service may supply a cross-host redirect, never a document's external URL.
  # @return [void] Out-of-scope records are indistinguishable from missing ones.
  def show
    scope = visible_documents
    scope = scope.where(document_category_id: params[:document_category_id]) if params[:document_category_id]
    document = scope.find_by(id: params[:id])
    return head :not_found unless document

    authorize! :read, document
    return head :not_found if document.url.present?
    return render plain: 'Missing file for this document.', status: :not_found unless document.file.attached?

    blob = document.file.blob
    raise 'Document downloads require private storage' if blob.service.public?

    redirect_to blob.url, allow_other_host: true
  end

  def new
    @document = Document.new
  end

  def edit
    @document = Document.find params[:id]
    authorize! :update, @document
  end

  def create
    @document = Document.new
    authorize! :create, @document
    if @document.update(resource_params)
      flash[:notice] = 'The document has been saved.'
      redirect_to action: :index, document_category_id: @document.document_category_id
    else
      render_form_with_errors(:new)
    end
  end

  def update
    @document = Document.find params[:id]
    authorize! :update, @document
    if @document.update resource_params
      flash[:notice] = 'Great job! The document has been updated.'
      redirect_to action: :index, document_category_id: @document.document_category_id
    else
      render_form_with_errors(:edit)
    end
  end

  def destroy
    @document = Document.find params[:id]
    authorize! :destroy, @document
    if @document.destroy
      flash[:notice] = 'Poof it\'s gone! Like it never existed...'
      redirect_to action: :index
    else
      flash[:error] = 'Sorry I was not able to delete that document.'
      redirect_to :back
    end
  end

  private

  def resource_params
    document = params.require(:document)
    MediaUpload.require_file!(document[:file]) if document.key?(:file)
    document.permit :file, :name, :description, :document_category_id, :url, :available_to_public, locality_ids: []
  end

  # @return [ActiveRecord::Relation<Document>] Includes unassigned documents
  #   in every locality and all localities when the visitor has selected none.
  def visible_documents
    Document.authorized_for(current_user).for_locality_id(Current.locality_id)
  end

  def collection
    scope = visible_documents
    scope = scope.where(document_category: parent) if parent
    scope.includes(file_attachment: :blob).order(:position)
  end
  memoize :collection

  def resource
    (parent&.documents || Document).authorized_for(current_user).find(params[:id])
  end
  memoize :resource

  def parent
    params[:document_category_id] ? DocumentCategory.find(params[:document_category_id]) : nil
  end
  memoize :parent
  helper_method :parent
end
