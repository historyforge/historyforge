const creationFields = {
  created_by: { type: 'creator', label: 'Created by', scopes: { created_by_eq: 'is' } },
  created_at: {
    type: 'text',
    label: 'Creation date',
    scopes: { created_at_eq: 'on a date or in a preset range', created_at_gteq: 'on or after', created_at_lteq: 'through' }
  }
}

export const creationQueryScopes = Object.values(creationFields).flatMap(field => Object.keys(field.scopes))

export function creationQueryFields({ presets }) {
  return {
    created_by: { ...creationFields.created_by, choices: [['My records', 'me']] },
    created_at: { ...creationFields.created_at, choices: presets }
  }
}

export function creatorQueryValue(creator, userId) {
  if (String(creator.id) === String(userId)) return 'me'
  if (!creator.login || /^(?:me|\d+)$/i.test(creator.login)) return String(creator.id)
  return creator.login
}

export function creationQueryCriteria(criteria, { userId, creator }) {
  const { creator_id, creation_date_range, creation_date_from, creation_date_to, ...query } = criteria
  if (creator_id) {
    query.created_by_eq = creatorQueryValue({ id: creator_id, login: creator?.login }, userId)
  }
  if (creation_date_range && creation_date_range !== 'custom') query.created_at_eq = creation_date_range
  if (!creation_date_range || creation_date_range === 'custom') {
    if (creation_date_from) query.created_at_gteq = creation_date_from
    if (creation_date_to) query.created_at_lteq = creation_date_to
  }
  return query
}

export function creationFormCriteria(criteria, { userId, presets, creatorIds }) {
  const { created_by_eq, created_at_eq, created_at_gteq, created_at_lteq, ...form } = criteria
  if (created_by_eq) {
    const value = created_by_eq.toLowerCase()
    const id = value === 'me' ? String(userId) : creatorIds.get(value) || value
    if (!/^[1-9][0-9]*$/.test(id)) throw new Error('Choose a person from the created_by suggestions.')
    form.creator_id = id
  }
  if (!created_at_eq && !created_at_gteq && !created_at_lteq) return form
  if (created_at_eq && (created_at_gteq || created_at_lteq)) {
    throw new Error('Use a single creation date, a preset, or a pair of date bounds.')
  }
  if (presets.some(([, value]) => value === created_at_eq)) {
    form.creation_date_range = created_at_eq
    return form
  }

  const from = created_at_eq || created_at_gteq
  const through = created_at_eq || created_at_lteq
  for (const date of [from, through].filter(Boolean)) {
    const timestamp = Date.parse(date)
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !Number.isFinite(timestamp) ||
        new Date(timestamp).toISOString().slice(0, 10) !== date) {
      throw new Error('Use YYYY-MM-DD for creation dates or choose a preset such as last30.')
    }
  }
  if (from && through && from > through) throw new Error('The start date must be on or before the end date.')
  form.creation_date_range = 'custom'
  if (from) form.creation_date_from = from
  if (through) form.creation_date_to = through
  return form
}
