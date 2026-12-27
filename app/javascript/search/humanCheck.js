// Reload the current HTML search (including the current grid sort) so Rails
// can issue a challenge for the page instead of returning the visitor to JSON.
export function requiresHumanCheck(response) {
  if (response.status !== 403 || response.headers.get('X-Human-Check') !== 'required') return false
  window.location.reload()
  return true
}
