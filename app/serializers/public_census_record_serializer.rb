# frozen_string_literal: true

# The versioned public representation. The census page's legacy JSON shape
# remains available to its existing callers through CensusRecordSerializer.
class PublicCensusRecordSerializer < CensusRecordIndexSerializer
  def serializable_hash
    super.merge(
      summary: object.summary,
      source: object.source,
      fields: object.fields.attributes,
      research: object.research,
      attribution: object.attribution,
    )
  end
end
