import axios from 'axios'

function censusCriteria(params = {}) {
  const { s, scope, summary_rows, facet, split_by, chart_mode, order, sort, locality_slug } = params
  return { s, scope, summary_rows, facet, split_by, chart_mode, order, sort, locality_slug }
}

export function censusViewURL(url, params, summary = false) {
  const criteria = censusCriteria(params)
  return axios.getUri({
    url,
    params: {
      ...criteria,
      facet: criteria.facet || (summary ? 'race' : undefined),
      f: summary ? undefined : params?.f,
      results: summary ? undefined : '1'
    }
  })
}

export function censusRecordURL(record, { census, params }) {
  const url = `/census/${record.jurisdiction}/${record.year}/${record.id}`
  if (!census || census.year !== record.year || census.jurisdiction !== record.jurisdiction) return url

  return axios.getUri({ url, params: { navigation: { ...censusCriteria(params), results: '1' } } })
}
