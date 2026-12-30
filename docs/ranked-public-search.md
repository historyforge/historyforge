# Ranked public search

[GlobalSearch::Search](../app/services/global_search/search.rb) searches the whole installation under anonymous permissions. The home page renders the form before any CMS content, including stored templates without a `{{content}}` slot. No CMS changes are required. Run the [backfill and verification](search-maintenance.md) before deploying the public route.

The HTML endpoint `GET /search` accepts `q` for free text, an optional `filter` and a one-based `page`. Search links preserve these values independently of the visitor’s grid and locality settings. A new form submission starts at page one. Use `person`, `building`, `photograph`, `census` or a permanent public schedule ID such as `us_federal_1920` to narrow results. Filters apply to destinations before ranking so people and buildings still match their spellings and addresses. A private or unknown filter is invalid.

```ruby
page = GlobalSearch::Search.call('Drake teachers', page: 1)
page.hits.map { |hit| [hit.result_type, hit.record.id, hit.source_type, hit.source.id, hit.score] }
page.next_page
```

Each hit contains the destination record and the winning source row. A PersonName leads to a Person and an Address leads to a Building. Census appearances remain independent. Use the source to explain a match. Render only public fields, follow the [name display rules](person-name-variants.md), and never serialize whole models to the client.

A page holds up to 20 hits. One extra identity determines whether another page exists. There is no total count. The service accepts up to 200 characters, 12 PostgreSQL tokens and 100 pages. Hyphenated words can produce multiple tokens. A nil next page means the end of matches or the depth limit. Stable tie breaks keep pages deterministic for unchanged data. Edits between requests can shift page boundaries.

## Matching and permissions

[Terms](../app/services/global_search/terms.rb) uses PostgreSQL to tokenize input and quote lexemes. Visitors cannot supply search operators. Each token must match within a single document. Names, captions, addresses and birthplaces use literal lexemes (weights A and C). English stemming applies to work and prose (B and D). English stop words can still match literal fields, including names like Will.

[Ranking](../app/services/global_search/ranking.rb) checks public schedule settings and the anonymous Building scope before ranking. It uses the request's settings snapshot. The crawler flag has no effect. The service reloads winners in batches through anonymous scopes and checks each child ID against its exact owner. Keep the [index verified](search-maintenance.md) before enabling search.

* `GlobalSearch::Terms::Invalid` indicates unacceptable input. A valid search can return an empty page.
* `GlobalSearch::Search::TimedOut` indicates a PostgreSQL statement timeout. The ceiling is two seconds per statement and respects tighter caller limits. The exception includes page and input length. The underlying database exception remains available as the cause.
* `GlobalSearch::Search::UnavailableEvidence` means a winning record or link failed the final lookup. The page fails closed. A concurrent edit can cause this. Investigate persistent discrepancies with `bin/rails search:verify`. Other database failures propagate.

## Ranking and cost

PostgreSQL cover density rewards weight, proximity and repeated occurrences. Each destination keeps its highest scoring document. Equal scores sort by destination type and ID, then source type and ID. Extra spellings cannot add votes to the score.

For a page ending at position K including lookahead, take the top K direct matches and the top K distinct child destinations. Each omitted candidate already trails K different destinations in its own branch. Combine both lists, take the best document per destination again, then apply the offset. This makes two index scans possible. It avoids sorting every direct match by destination, which spilled about 9 MiB to disk for New York in the first local plan. Broad queries still score all matching documents.

### Local measurements

On PostgreSQL 19 with 349,824 documents, ten public schedules and one client, the following are first-page medians in milliseconds over seven warm shuffled runs. Rails time includes tokenization, ranking, public record loading and transaction handling. It excludes application startup, settings loading, HTTP and rendering. The Rails query cache was disabled.

| Text | Destinations | Ranking SQL | Rails service |
|---|---:|---:|---:|
| Daisy Drake | 2 | 0.55 | 3.39 |
| Drake teachers | 3 | 0.57 | 3.58 |
| 319 E State St | 1 | 1.58 | 4.30 |
| School teachers | 1,002 | 3.75 | 9.95 |
| Smith | 2,907 | 9.47 | 15.05 |
| John | 7,560 | 17.23 | 23.66 |
| Ithaca | 15,156 | 32.60 | 38.13 |
| St | 98,380 | 68.41 | 73.73 |
| New York | 168,333 | 174.34 | 184.48 |

Run on a quiet local installation with a verified index.

```sh
EXPLAIN=1 bin/rails runner script/benchmark_global_search.rb
```

The [benchmark](../script/benchmark_global_search.rb) computes counts outside the timed calls. It compares identities, evidence, scores, ordering and lookahead on pages 1, 2 and 100 with an exhaustive window query using the same terms and visibility rules. All 27 comparisons agreed. The first-page plans used the vector GIN index with no disk sorts. New York used two parallel workers. These measurements do not establish concurrent throughput.

### Relevance checks

Daisy Drake returned one Person and one 1910 appearance. Drake teachers returned three appearances with the surname Drake and occupations Teacher, Music Teacher and School Teacher.

**A free-text address match can be misleading.** The sole match for 319 E State St was 1930 row 4805 at 319 W State St. The resident's middle initial E satisfied the direction. The terms occur in the same document but in different fields. Treat this as a regression case for structured address interpretation. Require an explicit direction to match the street prefix before describing a result as an exact address match.
