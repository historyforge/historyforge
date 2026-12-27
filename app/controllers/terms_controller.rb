# frozen_string_literal: true

class TermsController < ApplicationController
  include RestoreSearch
  include VerifyCsvDownload
  prepend_before_action :authenticate_user!, only: :index, if: -> { request.format.csv? }
  before_action :check_administrator_role
  before_action :load_vocabulary

  # Lists vocabulary terms for administrators or exports them after a verified CSV POST.
  def index
    params[:q] ||= {}
    params[:q][:s] ||= 'name asc'
    @search = @vocabulary.terms.includes(:vocabulary).ransack(params[:q])

    respond_to do |format|
      format.csv do
        return unless verify_csv_download(path: download_terms_csv_path(@vocabulary),
                                          retry_path: vocabulary_terms_path(@vocabulary, format: :csv))

        @terms = @search.result
        require 'csv'
        headers['Content-Disposition'] = "attachment; filename=\"#{@vocabulary.name}.csv\""
        headers['Content-Type'] = 'text/csv'
      end
      format.html do
        @terms = @search.result.page(params[:page] || 1)
      end
    end
  end

  def show
    @term = @vocabulary.terms.find params[:id]
  end

  def peeps
    @term = @vocabulary.terms.find params[:term_id]
    records = @term.records_for(params[:year].to_i)
    return head :no_content unless records

    @records = records.page(params[:page] || 1).per(10)
    render_html_template partial: 'peeps'
  end

  def new
    @term = @vocabulary.terms.build
  end

  def create
    @term = @vocabulary.terms.new resource_params
    if @term.save
      flash[:notice] = 'Added the new term.'
      redirect_to action: :index
    else
      render_form_with_errors(:new)
    end
  end

  def edit
    @term = @vocabulary.terms.find params[:id]
  end

  def update
    @term = @vocabulary.terms.find params[:id]
    if @term.update resource_params
      flash[:notice] = 'Updated the term.'
      redirect_to action: :index
    else
      if @term.is_duplicate?
        @term.merge!
        flash[:notice] = 'Merged the term!'
        redirect_to action: :index
      else
        render_form_with_errors(:edit)
      end
    end
  end

  def destroy
    @term = @vocabulary.terms.find(params[:id])
    if @term.destroy
      flash[:notice] = 'Deleted the term.'
      redirect_to action: :index
    else
      flash[:error] = "Sorry couldn't do it."
      redirect_back fallback_location: { action: :index }
    end
  end

  def import
    service = ImportTerms.new(params[:file], @vocabulary)
    service.run
    flash[:notice] = "Added #{service.added} terms to #{@vocabulary.name}. Found #{service.found} already existing."
  rescue
    flash[:error] = 'An error got in the way. Check that your file is a CSV with a single column containing the terms you wish to import.'
  ensure
    redirect_to action: :index
  end

  private

  def load_vocabulary
    @vocabulary = Vocabulary.find params[:vocabulary_id]
  end

  def resource_params
    params.require(:term).permit(:name, :ipums)
  end
end
