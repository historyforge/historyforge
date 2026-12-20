# Sitemap performance

A cold index seeks the smallest eligible primary key after each occupied
range. Each included resource type needs one `MIN(id)` query per occupied
range and one final empty seek unless the last range reaches the maximum
supported ID. A cold Building shard plucks reviewed IDs in one query. A cold
Person shard plucks IDs and update timestamps in one query, then runs one
grouped maximum per public census year for overlapping Person IDs. Each
grouped query filters to public reviewed records and calculates the later of
their update and review times. Ruby merges the per-year results with each
Person's own update time. An empty shard stops after the initial lookup.

Previously, the 15-minute index cache stored shard URLs and rebuilt the XML
on every request. The shard caches stored XML for 15 minutes. Rack already
supplied a body-derived ETag and supported 304 responses after controller
rendering. The previous cache used no race window, so multiple requests could
regenerate an expired entry. The new 24-hour cache stores the final XML and its
content validator. Warm requests skip sitemap data queries, XML generation,
and hashing the XML body. A matching ETag skips rendering and transfers no
XML. FileStore still reads and decompresses the entry, and the controller
still loads the request's settings. Revalidation preserves immediate
visibility checks and still requires an HTTP request.

Production uses the installation's existing Rails FileStore directory. Expect
one compressed entry per requested nonempty shard and rendered index variant
for each canonical origin. On the local sample below, the dense Person shard
stored about 275 KiB for 4.78 MiB of XML. The Building shard stored about
26 KiB for 619 KiB of XML. The validator adds only a small amount per entry.
FileStore keeps expired files on disk until accessed or cleaned up, so old
cache keys and variants can remain after a deployment or configuration change.

## Local measurements

The measurements used PostgreSQL and FileStore on a read-only local Ithaca
snapshot with 10 public census years. Medians are from five cold and seven
warm requests per endpoint. The settings cache was warm. Timings include local
request processing and exclude network and proxy costs.

| Request | Cold SQL queries | XML bytes | Cold before → after | Warm 200 before → after | Warm 304 before → after |
| --- | ---: | ---: | ---: | ---: | ---: |
| Index | 8 | 635 | 5.91 → 4.44 ms | 1.72 → 1.27 ms | 1.62 → 1.24 ms |
| Person shard, 43,960 records | 11 | 5,011,550 | 1,519 → 1,554 ms | 9.83 → 8.47 ms | 9.15 → 7.47 ms |
| Building shard, 8,930 records | 1 | 634,174 | 136 → 135 ms | 2.28 → 2.09 ms | 2.18 → 1.95 ms |

Each endpoint used zero sitemap data queries on warm requests before and after
the change. The largest reduction is in how often cold work runs. For a
continuously requested key, the nominal refresh interval is 96 times longer.

## Shard-size decision

Keep the 50,000-ID ranges. In a separate run of the updated code, a 10,000-ID
slice of the dense Person shard produced 7,744 URLs. Each sample still issued
11 queries.

| Cold Person shard | 50,000-ID range | 10,000-ID range |
| --- | ---: | ---: |
| Request time | 1,597 ms | 279 ms |
| SQL time | 139 ms | 47 ms |
| Ruby allocations | 5.1 million | 0.91 million |
| XML bytes | 5,011,550 | 882,926 |
| Process peak RSS during the benchmark run | 346 MiB | 228 MiB |

Peak RSS includes Rails startup, index requests, and five generations of the
sample shard. Production workers and concurrent traffic will have different
memory profiles. The 10,000-ID ranges increased the full index from 6 to 27
shard URLs, index size from 635 to 2,438 bytes, and cold index queries from 8
to 29. A full crawl would request 21 additional files, and a cold pass would
repeat the fixed per-shard census queries for each new Person shard. Changing
the range would also change the contents of existing shard URLs. The current
range fits the [sitemap protocol limits](https://www.sitemaps.org/protocol.html)
of 50,000 URLs and 50 MiB per file in this sample.

Measure cold-shard latency, worker memory during overlapping misses, and cache
disk use on the largest installations. Dense Person shards spend most of
their cold request time outside PostgreSQL. If generation pressure is material
with the longer TTL, measure a smaller Person range across a complete crawl
before changing the shard layout. Installations approaching 50,000 occupied
ranges across both resource types would also need multiple indexes to stay
within the protocol's separate index entry limit.
