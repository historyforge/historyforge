# Public Building API v1

`GET /api/v1/buildings/:id` returns one building as `application/json`. The
ID must be numeric. The `.json` suffix is optional. The endpoint requires no
login and uses the same read permissions as the HTML building page. Anonymous
callers may read reviewed buildings and their readable evidence from public
census years. Signed-in callers may have access to additional buildings and
evidence. Signed-in responses carry `Cache-Control: no-store`.

Use the [Building index](public-api-indexes.md) to browse or search for records.

People visibility controls `person_url` on census observations. The public
People setting makes those links available to everyone. A signed-in caller can
also see them when private People access is enabled. A building and its readable
census sources remain available when People is disabled.

| Field | Meaning |
| --- | --- |
| `id`, `name`, `canonical_url` | The installation's numeric building ID, display name, and absolute URL of the HTML building page. Use the canonical URL to identify a building across installations. |
| `summary`, `description` | The generated plain-text summary and the display description. When evidence supports a summary, the description uses it. Otherwise the description uses the authored building description as plain text. Either can be `null`. |
| `summary_source_links` | The summary's citations, each with a display `label` and absolute `url` pointing to the relevant section of the HTML building page. An unavailable summary has no citations. |
| `primary_address`, `historical_addresses` | Address objects with `street_address`, `place`, `postal_code`, and `as_of_year`. An address value may be `null`, and a building without addresses has a `null` primary address. Historical addresses list the other recorded addresses, newest dated first, with undated addresses last. |
| `locality` | An object with the locality's numeric `id` and `name`, or `null`. |
| `building_types` | An array of building types, each with a numeric `id` and `name`. |
| `construction` | An object with `stories`, `frame`, `lining`, an array of `architects` by name, and `built_year`, `built_circa`, `demolished_year`, `demolished_circa`, and `demolished`. Missing facts may be `null`. A known demolition with an unknown year has `demolished: true` and `demolished_year: null`. A `null` demolition status indicates no demolition fact is recorded. |
| `coordinates` | An object with numeric `latitude` and `longitude`, or `null` when either coordinate is missing. |
| `predecessors`, `successors` | Readable related buildings. Each item has `building_id`, `canonical_url`, `transition_type` (`split` or `combination`), and a nullable `effective_year`. Entries sort by effective year, then building ID, with undated links last. |
| `census_observations` | Readable census observations, sorted by `year` and `record_id`. Each includes an absolute `source_url`, `origin_building_id`, a `recorded_address` from the census transcription, and a `person_url` for the linked HTML Person page when readable and visible. The address and Person URL can be `null`. |
| `source_links`, `media_links` | Links to readable narratives and to readable photographs, audio, and video, respectively. Every link includes `type` (`narrative`, `photograph`, `audio`, or `video`), `id`, and an absolute `url` for its page. |

Collections are empty arrays when there is no readable evidence. Join census
observations to census records using `year` and `record_id` together. IDs can
repeat in different census years. The observation's `origin_building_id`
identifies the building on the source row. When the observation originated on
a predecessor, join this ID to `predecessors[].building_id`.

A split's effective year is the first year the successor is recorded separately.
The successor can show readable census evidence from the predecessor for years
before the split. A combination's effective year is the first year the dwellings
are recorded as one. The combined building can show readable census evidence
from its individual predecessor dwellings before their combination dates.
Keep each row tied to its recorded building and address when displaying that
evidence.

Set `API_CORS_ORIGINS` to a comma-separated list of exact origins for
cross-origin browser access and restart the app. Include the scheme and any
non-default port, without a trailing slash. Listed origins can read GET and
HEAD responses in browser JavaScript without credentials. Building and
[Person](public-person-api.md) share this configuration.

| Status | Response |
| --- | --- |
| `403 Forbidden` | `{"error":"forbidden"}` when the caller cannot read the building. |
| `404 Not Found` | `{"error":"not_found"}` for an unknown numeric building ID. |
| `429 Too Many Requests` | `{"error":"rate_limit_exceeded"}` with a `Retry-After: 60` header. |

GET and HEAD share a quota with the Person API. The default is 120 requests
per minute per client IP in each application process. Set
`API_REQUESTS_PER_MINUTE` to change the limit, or set it to `0` to disable it.
Restart the app after changing the value. CORS preflight requests are exempt.
