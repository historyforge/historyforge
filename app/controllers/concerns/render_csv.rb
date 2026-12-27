# frozen_string_literal: true

# Streams supported grid columns after a cleared visitor submits the download form.
module RenderCsv
  extend ActiveSupport::Concern

  include VerifyCsvDownload

  private

  # @param filename [String] The filename stem without the HistoryForge prefix.
  # @param resource_class [Class] The model used to translate column labels.
  # @param path [String] The local route that accepts the download POST.
  # @param retry_path [String] The local GET route that starts a new download.
  # @param values_for [Proc, Method, nil] Optional formatter receiving a row and its supported column names.
  # @yield Set up @search after the human check and POST if the caller has deferred it.
  def render_csv(filename, resource_class, path:, retry_path: path, values_for: nil)
    return unless verify_csv_download(path:, retry_path:)

    yield if block_given?
    columns = @search.csv_columns
    values_for ||= ->(row, fields) { fields.map { |field| row.public_send(field) } }
    # Loading the results first because Current.locality_id gets reset after headers are sent.
    # If the query hasn't run yet, then it never gets the locality scope.
    results = @search.results
    headers['X-Accel-Buffering'] = 'no'
    headers['Content-Type'] = 'text/csv; charset=utf-8'
    headers['Content-Disposition'] = "attachment; filename=\"historyforge-#{filename}.csv\""
    headers['Last-Modified'] = Time.zone.now.ctime.to_s
    self.response_body = Enumerator.new do |csv|
      csv << CSV.generate_line(columns.map { |field| Translator.label(resource_class, field) })
      results.each do |row|
        csv << CSV.generate_line(values_for.call(row, columns))
      end
    end
  end
end
