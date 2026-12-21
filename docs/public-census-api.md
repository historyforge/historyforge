# Public Census Record API v1

Browse census records with `GET /api/v1/census/:jurisdiction/:year`. Follow
an item's `detail_url` to `GET /api/v1/census/:jurisdiction/:year/:id` for the
full [public representation](public-census-records.md). Both endpoints accept
HEAD and the optional `.json` suffix. For example,
`GET /api/v1/census/us/1910?q=Stone&limit=10` searches the 1910 US federal census.

| Collection parameter | Meaning |
| --- | --- |
| `q` | Case-insensitive literal text to match in the recorded name. Surrounding whitespace is ignored. The trimmed query can contain up to 100 characters. |
| `locality_id` | Positive numeric ID of the locality recorded on the census row. |
| `limit` | Page size from 1 to 100. Defaults to 50. |
| `cursor` | The previous page's opaque `next_cursor`. URL-encode it and keep the same census and filters. |

The collection returns `items` in ascending numeric ID order and a
`next_cursor` that is null at the end. An empty page has `items: []` and a
null cursor. Records can change between page requests.

Both endpoints serve reviewed records from censuses enabled for public access.
A signed-in session sees the same corpus and receives
`Cache-Control: no-store`.

| Status | JSON error |
| --- | --- |
| `400 Bad Request` | `invalid_query` for unsupported collection parameters or malformed filters or page size. |
| `400 Bad Request` | `invalid_cursor` for an invalid cursor or one issued for another census, resource, or set of filters. |
| `403 Forbidden` | `forbidden` for a registered census with public access disabled. |
| `404 Not Found` | `not_found` for an unknown census or a missing or nonpublic record. |
| `429 Too Many Requests` | `rate_limit_exceeded` with a `Retry-After` header. |

GET and HEAD share the public v1 API quota with the People and Building
endpoints. `API_CORS_ORIGINS` enables credential-free browser access from
exact configured origins. CORS preflight is exempt from the quota.
