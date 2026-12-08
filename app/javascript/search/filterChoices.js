export function choiceValues(criteria) {
  const values = criteria && typeof criteria === 'object' ? Object.values(criteria) : [criteria]
  return values.filter(value => value != null && value !== '').map(String)
}
