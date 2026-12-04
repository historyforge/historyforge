# frozen_string_literal: true

module PublicRecordIndex
  private

  def render_record_index(scope, serializer)
    page = Api::V1::RecordIndex.new(scope, request.query_parameters).page
    options = url_options.except(:_recall)
    items = page.records.map { |record| serializer.new(record, url_options: options).serializable_hash }
    render json: { items:, next_cursor: page.next_cursor }
  rescue Api::V1::RecordIndex::InvalidQuery
    render json: { error: 'invalid_query' }, status: :bad_request
  rescue Api::V1::RecordIndex::InvalidCursor
    render json: { error: 'invalid_cursor' }, status: :bad_request
  end
end
