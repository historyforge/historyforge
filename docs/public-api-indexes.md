# Public API v1 indexes

Use `GET /api/v1/buildings` and `GET /api/v1/people` to browse and search an
installation's public records. Both endpoints also accept HEAD and the
optional `.json` suffix.

The [public census API](public-census-api.md) uses the same pagination
conventions for each registered census.

| Parameter | Meaning |
| --- | --- |
| `q` | Case-insensitive literal text to match. Surrounding whitespace is ignored. Supply up to 100 characters after trimming. Buildings match names and recorded street addresses, including historical ones. People match primary and alternate names. |
| `locality_id` | Positive numeric ID of the installation locality. People match recorded locality associations. |
| `limit` | Page size from 1 to 100. Defaults to 50. |
| `cursor` | The previous page's opaque `next_cursor`. URL-encode the value and reuse the same resource and filters. |

For example, `GET /api/v1/buildings?q=State%20St&limit=1` might return:

```json
{
  "items": [
    {
      "id": 123,
      "name": "Cedar House",
      "canonical_url": "https://history.example.org/buildings/123",
      "detail_url": "https://history.example.org/api/v1/buildings/123",
      "primary_address": {
        "street_address": "14 State St",
        "place": "Ithaca",
        "postal_code": "14850",
        "as_of_year": 1910
      },
      "locality": { "id": 4, "name": "City of Ithaca" }
    }
  ],
  "next_cursor": null
}
```

A Building item includes `primary_address` and `locality`, each nullable, in
the [Building detail API](public-building-api.md) format. A Person item includes
`birth_year` and `death_year`, which are null unless a year is recorded and
marked non-estimated. Use `detail_url` for the full
[Person](public-person-api.md) or Building representation.

Results are ordered by ascending numeric ID. Each record appears once even if
several addresses or names match. An empty response has `items: []` and a null
cursor. A null `next_cursor` also marks the last page. A multi-page crawl can
observe record changes made between requests.

Both indexes apply the read permissions of their detail endpoints. Building
access is independent of the People setting. The People index requires public
People access. Signed-in responses use `Cache-Control: no-store`.

| Status | Response |
| --- | --- |
| `400 Bad Request` | `{"error":"invalid_query"}` for unsupported query parameters, malformed filters, or an invalid page size. |
| `400 Bad Request` | `{"error":"invalid_cursor"}` for an invalid cursor or one issued for another resource or filter set. |
| `403 Forbidden` | `{"error":"forbidden"}` when public People access is disabled for the People index. |
| `429 Too Many Requests` | `{"error":"rate_limit_exceeded"}` with a `Retry-After` header. |

GET and HEAD share the existing public API quota with both detail endpoints.
`API_CORS_ORIGINS` allows credential-free browser access from the same exact
origins as the detail endpoints. CORS preflight is exempt from the quota.
