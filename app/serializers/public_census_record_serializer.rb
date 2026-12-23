# frozen_string_literal: true

# The detailed Census representation served by the versioned public API.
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
