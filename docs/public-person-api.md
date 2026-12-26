# Public Person API v1

`GET /api/v1/people/:id` returns one Person as `application/json`. The `.json`
suffix is optional. It requires no login and uses the same census permissions
as the HTML Person page. Anonymous callers receive reviewed records from public
census years. Signed-in callers may receive additional records their permissions
allow. Signed-in responses are marked `Cache-Control: no-store`. The endpoint
has no write operations.

Use the [Person index](public-api-indexes.md) to browse or search for records.

Use Cross-Origin Resource Sharing (CORS) when a website hosted separately from
HistoryForge needs to read Person records directly from browser JavaScript. For
example, a kiosk at `https://kiosk.example.org` can fetch and display Person
records from your installation once you add the kiosk's origin to the list.

Set `API_CORS_ORIGINS` to a comma-separated list of exact origins, such as
`https://kiosk.example.org,http://localhost:5173`, and restart the app. Include
the scheme and any non-default port, without a trailing slash. Browsers let
JavaScript from those origins read responses to GET and HEAD requests made
without credentials. Leave the list empty if you have no separate browser
client.

The list governs what browsers let JavaScript read. Anyone can still read
public Person records by opening the API URL directly, using a command-line
tool such as curl, or calling from a server. Census publication settings and
record permissions determine which evidence appears. An installation that needs
to restrict the API itself to a kiosk would need server-side access controls.

| Field | Meaning |
| --- | --- |
| `id`, `name`, `canonical_url` | The installation's numeric Person ID, preferred editorial name, and absolute URL of the HTML Person page. The preferred name can include a prefix, middle name, and suffix. Use the canonical URL to identify the Person across installations. |
| `alternate_names` | The distinct first-and-last-name cross-references shown on the Person page. Differences confined to a middle name, initial, prefix, or suffix do not create a cross-reference. See [Person name variants](person-name-variants.md) for the display rules. |
| `summary`, `description` | The census narrative and a plain-text description. The narrative can be `null` when the readable rows do not support an account of residence, household, school, or work. The description uses the narrative when available and otherwise uses the Person's public description as plain text. |
| `summary_source_links` | The census records cited in the narrative, each with `year`, `record_id`, `url`, and a display `label`. This can include a readable household head's row in addition to the Person's own observations. |
| `birth_year`, `death_year` | Integer years explicitly marked as non-estimated on the Person, or `null`. |
| `census_observations` | Records the caller can read, ordered by year then record ID. Each has `id`, `year`, `name`, `occupation`, `race`, `sex`, `age`, and `pob`. The name reflects the full transcription for that appearance. `relation_to_head` is present where the census supports it. Values are as stored and can include nulls, codes, or transcription markers. |
| `source_links` | One link per observation, with `year`, `record_id`, and the absolute census record `url`. Join using the observation's `year` and `id` together. Record IDs can repeat across census years. |
| `relationships` | Readable evidence of a shared census household. The API applies census-specific household boundaries, including ward, and excludes households with ambiguous heads. Each item has `type` (`census_household_member`), the related `person_id` and `person_url`, and `source_links` for the two supporting records. A Person can appear more than once when multiple records support the relationship. The related Person is linked by URL, and the household link does not establish kinship. |

Collections are empty arrays when there is no readable evidence. A denied read returns
HTTP 403 with `{"error":"forbidden"}`. An unknown numeric Person ID returns
HTTP 404 with `{"error":"not_found"}`.

The public API defaults to 120 requests per minute per client IP. Set
`API_REQUESTS_PER_MINUTE` to a positive integer to change the limit,
or set it to `0` to disable the limit. Restart the app after changing the
value. GET and HEAD requests share one quota across public API controllers
that include `PublicApiRateLimit`, including the Person and [Building APIs](public-building-api.md).
CORS preflight requests do not count. Requests over the limit receive HTTP 429 with
`{"error":"rate_limit_exceeded"}` and a `Retry-After: 60` header.

Verify that Rails sees the visitor's IP behind your reverse proxy. Visitors
on a shared network can share a quota. Each Puma process keeps its own
counters, which reset when the process restarts.
For one quota across multiple workers or containers, enforce it at a shared
proxy or gateway.
