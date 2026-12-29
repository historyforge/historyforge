// The hosted settings service only knows about projects on Airbrake itself.
export function airbrakeOptions({ app_id, api_key, host }) {
  return {
    projectId: app_id,
    projectKey: api_key,
    host,
    remoteConfig: !host || host.replace(/\/$/, '') === 'https://api.airbrake.io'
  }
}
