# Ranked public search

[GlobalSearch::Search](../app/services/global_search/search.rb) searches records the visitor can read within the selected locality. Open **Data → Search HistoryForge** or place `{{global_search}}` in a CMS homepage template. Run the [backfill and verification](search-maintenance.md) before deploying the public route.

The HTML endpoint `GET /search` accepts `q` for free text, an optional `filter` and a one-based `page`. Search links preserve these values independently of saved grid filters. Changing the locality restarts the search at page one. A new form submission starts at page one. Use `person`, `building`, `photograph`, `census` or an available permanent schedule ID such as `us_federal_1920` to narrow results. Filters apply to destinations before ranking so people and buildings still match their spellings and addresses. An unavailable or unknown filter is invalid.

```ruby
page = GlobalSearch::Search.call('Drake teachers', page: 1)
page.hits.map { |hit| [hit.result_type, hit.record.id, hit.source_type, hit.source.id, hit.score] }
page.total
page.next_page
```

With a locality selected, people must belong to that locality. Buildings and census rows use their own locality. Photographs qualify through at least one readable person or building in the locality. These checks apply to keyword matches, partial names, spelling suggestions and structured filters. On a first-page miss, **Search all localities** clears the picker and reruns the same query and filters. The selection stays cleared for subsequent searches.

Each hit contains the destination record and the winning source row. A PersonName leads to a Person and an Address leads to a Building. Census appearances remain independent. Use the source to explain a match. Render only public fields, follow the [name display rules](person-name-variants.md), and never serialize whole models to the client.

A page holds up to 20 hits. The heading shows the exact number of distinct readable destinations. The same total determines whether another page exists. The service accepts up to 200 characters and 12 PostgreSQL tokens. For multiple pages, enter a page number and press Enter or choose **Go** to jump directly to that page with the current search criteria. Hyphenated words can produce multiple tokens. A nil next page means there are no more matches. Stable tie breaks keep pages deterministic for unchanged data. Edits between requests can shift page boundaries.

The site excludes `/search` from robots.txt crawling and sends `noindex, nofollow` and `no-store` on search responses. Recognized bots receive a 404. When reCAPTCHA is configured, anonymous visitors need the shared human check before opening the instructions or any results page. Verification returns them to the requested query and page. A successful check lasts 24 hours. Signed-in visitors skip it.

## Matching and permissions

[Terms](../app/services/global_search/terms.rb) uses PostgreSQL to tokenize input and quote lexemes. Visitors cannot supply search operators. Each token must match within a single document. Names, captions, addresses and birthplaces use literal lexemes (weights A and C). English stemming applies to work and prose (B and D). English stop words can still match literal fields, including names like Will.

[Ranking](../app/services/global_search/ranking.rb) uses the same schedule settings as the census grid. Guests see public schedules and signed-in visitors also see schedules enabled for members. Each destination must pass the visitor’s live read scope before ranking. The same rules apply to gallery images. An **Unreviewed** badge identifies a readable, unreviewed census appearance, building or photograph. An address uses the building’s status. People have no review step. The service reloads winners in batches through those same scopes and checks each child ID against its exact owner. Keep the [index verified](search-maintenance.md) before enabling search.

* `GlobalSearch::Terms::Invalid` indicates unacceptable input. A valid search can return an empty page.
* `GlobalSearch::Search::TimedOut` indicates a PostgreSQL statement timeout. The ceiling is two seconds per statement and respects tighter caller limits. The exception includes page and input length. The underlying database exception remains available as the cause.
* `GlobalSearch::Search::UnavailableEvidence` means a winning record or link failed the final lookup. The page fails closed. A concurrent edit can cause this. Investigate persistent discrepancies with `bin/rails search:verify`. Other database failures propagate.

## Forgiving searches

These rules use the existing index. They require no rebuild or extra writes.

* Street suffixes and cardinal directions accept short and long forms, including periods. With a number or suffix, an explicit direction binds the street components in order. Omitting the direction lets either side match. This is a text search, so a match alone does not establish an exact street address.
* On a first-page miss, try name beginnings in People, their recorded spellings and readable census appearances. Check first and last in either order, with an optional middle part between them. Each part must start a separate field on one spelling. At least one part needs three letters. The page labels these results and carries `partial=names` through pagination. Choose **Search partial names** to request this mode even when ordinary matches exist.
* If neither search finds a result, offer up to three **Did you mean** links. Only the visitor can choose a correction. For queries of up to four simple words or numbers, try one insertion, deletion, substitution or adjacent transposition in one word of 4–14 ASCII letters. Keep the other terms and the destination filter. Later pages never initiate another search mode.

[Suggestions](../app/services/global_search/suggestions.rb) probes the vector GIN index for each candidate. It checks up to 24 matching readable documents per candidate against the original projected fields and current ownership. A stem alone cannot justify a suggestion. Order by supporting documents capped at 12, then edit priority and stable tie breaks. This bounded sample can miss a spelling. A suggested spelling reflects the records, which may themselves contain transcription errors.

## Suggested filters

The keyword page offers **Try structured filters** alongside the usual results. Select a collection or census year to run one reading. A year link means that schedule can express the criteria. It does not promise any matches.

[Interpretations](../app/services/global_search/interpretations.rb) checks the record type selector and any leading collection word. A query like `women born in Italy` can offer both People and census schedules. Starting it with `people` limits the proposal to People. A request for Buildings never produces an interpretation for People, even if the text starts with `people`.

### People, Buildings and Photographs

| Visitor text | Suggested reading |
|---|---|
| `people born before 1900` | Stored birth year before 1900. The results identify estimated years and birthplaces. Death years use `died`. |
| `people named Drake` | First or last name contains Drake. Use `forename` and `surname` for separate conditions on one spelling. |
| `commercial buildings built before 1900` | Commercial building type and year built before 1900. Use `demolished` for the other endpoint. |
| `buildings as of 1900` | At least one known endpoint, construction no later than 1900 and demolition no earlier. Missing endpoints leave the interval open. The shared grid filter excludes dates outside 1500–2100. |
| `buildings on State Street built before 1900` | Address keywords, including street abbreviations, on one current or historical address. The year applies to the building. |
| `buildings street State 2 stories` | Street name contains State and story count equals two. Use `named` for building name and `type` for a type from BuildingType. |
| `photos of State in 1954` | Caption or description matches State and the stored date or range overlaps 1954. The original date label stays visible. |
| `caption State Street before 1960` | The caption contains State Street and the stored date or range ends before 1960. Use `description` to restrict text to that field. |

[ResourceMatches](../app/services/global_search/resource_matches.rb) combines current public fields with the existing document index. It keeps one source per destination before pagination, then checks ownership again when loading the page. The People grid now exposes birth and death year comparisons. People name searches also check preferred names missing from associated spellings, so they stay on the public results page. Building address keyword rules likewise have no equivalent grid predicate. Compatible building filters can open the Buildings grid or the Forge.

Photographs use public caption, description and structured dates. The media list's broader text search includes reviewer notes and linked names. The public result page therefore handles these searches directly. Run the photograph date recovery task from #910 for legacy records. A date label alone is display text and cannot establish a searchable interval. The original label, including any uncertainty, remains visible.

A search for `in 1939` includes a photograph dated `ca. 1938-1940` once its boundaries are stored. The entire period must fall before or after a comparison year. Incomplete ranges are excluded. No search document rebuild is needed.

On local data, all eleven tested People and Buildings grid handoffs agreed by complete destination ID set. The State Street example returned 61 buildings.

### Census schedules

| Visitor text | Suggested reading |
|---|---|
| `born in Italy, immigrated before 1900` | Birthplace equals Italy and immigration year is at least 1000 and less than 1900. Available in 1900, 1910, 1920 and 1930 when available. |
| `Italian` | Separate choices for birthplace, father's birthplace, mother's birthplace, mother tongue and language spoken, where available. |
| `1920 census women aged over 30` | Only 1920, recorded sex F and age 31 through 130. |
| `school teachers` | Occupation contains “school teacher”. On schedules with industry, also accept occupation containing “teacher” and industry containing “school” together. |
| `Drake born in New York` | Birthplace equals New York and the same appearance matches the keyword Drake. |
| `surname Drake street State` | Surname contains Drake and street name contains State. |

[Phrases](../app/services/global_search/phrases.rb) recognizes fixed phrases and binds comparisons to their fields. Use `in`, `before` or `after` with born, immigrated or naturalized, and `age`, `aged`, `over` or `under` with age. Birth year means a recorded birth year. No year is estimated from age. The text cues forename, surname, street, occupation and industry each take one word. Unsupported logic such as OR, negation and repeated fields gets no combined proposal. Other words stay visible as keywords.

[CensusVocabulary](../app/services/global_search/census_vocabulary.rb) checks the installation's birthplace and language terms for the longest matching phrase. For example, try `father born in Italy` or `mother tongue Italian`. The initial adjective list covers English, French, German, Irish, Italian and Polish. These offer choices about recorded fields without inferring ethnicity. Missing vocabulary terms cannot supply an interpretation.

[CensusFilters](../app/services/global_search/census_filters.rb) builds the [grid comparisons](search-fields.md) only for available schedules with every required field. It omits conditional supplemental fields. Historical years run from 1000 through the census year, excluding codes such as 998 and 999. Age comparisons use 0 through 130. The browser sends `q`, a permanent schedule ID in `filter` and a named `interpret` choice. Each request regenerates and validates that choice before applying it to authorized census records. Selected results use stable record ID order and show the relevant answers. No index rebuild is needed.

All visitors get grid and Forge links when the grid can reproduce every search criterion. The links and the census list return link from the Forge carry the selected locality. Search, grid and map apply the visitor’s permissions. Residual keywords need the search vector. The Forge maps matching residents with visible mapped buildings.

On local data the Italy and immigration query returned 30, 37, 27 and 23 appearances by year respectively. The 1920 school teacher reading returned 143 appearances. All 80 tested combinations of readings and schedules without residual keywords agreed with the anonymous census grid by complete record ID set.

## Ranking and cost

PostgreSQL cover density rewards weight, proximity and repeated occurrences. Each destination keeps its highest scoring document. Equal scores sort by destination type and ID, then source type and ID. Extra spellings cannot add votes to the score.

The ranking query keeps direct and child matches in separate branches so PostgreSQL can plan each scan independently. It applies `DISTINCT ON` to their union to choose one source per destination. [ResultWindow](../app/services/global_search/result_window.rb) counts these winners with `COUNT(*) OVER ()` before pagination. Structured searches use the same window after their filters and deduplication. Only an empty page after page one needs a second count, since no row carries the total.

On local PostgreSQL 19 with 351,184 documents, seven warm runs with exact totals gave median guest ranking times of 3 ms for blacksmith (247 results), 26 ms for Smith (2,907) and 552 ms for New York (168,333). The corresponding Rails service times were 13, 38 and 564 ms. All 33 comparisons against the exhaustive ranking agreed on identities, scores, order, totals and next pages.

### Deep pagination

The benchmark checks the first, second, middle and last pages against an independent exhaustive ranking. It times the first, middle and last pages in shuffled order. For an even number of pages it uses the earlier of the two middle pages.

Local PostgreSQL 19, 351,184 documents, one anonymous visitor across all localities, seven warm runs per page. Times are median Rails service milliseconds, excluding HTTP and rendering.

| Query | Matches | Last page | First | Middle | Last |
| --- | ---: | ---: | ---: | ---: | ---: |
| Smith | 2,907 | 146 | 45 | 39 | 39 |
| Ithaca | 15,156 | 758 | 89 | 93 | 101 |
| St | 98,380 | 4,919 | 361 | 463 | 433 |
| New York | 168,333 | 8,417 | 581 | 737 | 788 |

All eleven benchmark queries agreed with the reference. The slowest measured Rails call took 1,169 ms. The two-second database statement timeout remains in effect. These measurements cover one client and do not establish concurrent throughput.

### Earlier permission checks before exact counts on PostgreSQL 19

First-page Rails service medians in milliseconds, seven shuffled warm runs per query and locality with the query cache off. One local client called `GlobalSearch::Search.call` with settings loaded, excluding HTTP and rendering. The baseline at `b7d8669f` used the same public search for every visitor. Both versions ran on the same isolated database with ten public schedules. The rebuild added 1,360 documents to 349,824 (+0.39%). Measurements below follow index maintenance.

| Locality | Query | Baseline | Guest | Member without roles | Administrator |
| --- | --- | ---: | ---: | ---: | ---: |
| All | Daisy Drake | 4.86 | 7.85 | 9.36 | 8.03 |
| All | blacksmith | 10.97 | 12.44 | 17.47 | 11.55 |
| All | Smith | 18.77 | 34.81 | 36.11 | 30.81 |
| All | New York | 199.56 | 344.83 | 371.15 | 382.56 |
| Ithaca (City) | Daisy Drake | 12.73 | 12.85 | 12.63 | 11.41 |
| Ithaca (City) | blacksmith | 16.69 | 17.30 | 18.13 | 16.83 |
| Ithaca (City) | Smith | 64.79 | 63.54 | 68.87 | 61.36 |
| Ithaca (City) | New York | 381.61 | 342.23 | 349.57 | 346.90 |

All eight guest pages matched the baseline in destination, source, score, order and lookahead. Broad installation-wide queries pay the largest cost because each matching destination now needs a live permission check. Searches within a locality already checked destination rows. The local results do not measure concurrent throughput.

Run `bin/rails runner script/benchmark_global_search.rb` as a guest or set `SEARCH_USER_ID` to a local user ID for the same checks with that account's permissions. The eleven queries agreed with exhaustive ranking on pages 1, 2 and 100 for both a guest and an administrator. For **blacksmith**, the guest could read 247 results and the administrator could read 251, including four additional census records.

### Earlier public-only measurements

On PostgreSQL 19 with 349,824 documents, ten public schedules and one client, the following are first-page medians in milliseconds over seven warm shuffled runs. Rails time includes tokenization, ranking, public record loading and transaction handling. It excludes application startup, settings loading, HTTP and rendering. The Rails query cache was disabled.

| Text | Destinations | Ranking SQL | Rails service |
|---|---:|---:|---:|
| Dai Dra | 4 | 9.11 | 20.78 |
| Daisy Drake | 2 | 0.55 | 4.96 |
| Drake teachers | 3 | 0.59 | 6.43 |
| 319 E State St | 0 | 1.88 | 17.31 |
| School teachers | 1,002 | 3.31 | 14.30 |
| Smith | 2,907 | 7.89 | 13.73 |
| John | 7,560 | 15.42 | 24.87 |
| Ithaca | 15,156 | 29.29 | 37.06 |
| St | 98,380 | 60.33 | 72.40 |
| New York | 168,333 | 163.79 | 179.06 |

Run on a quiet local installation with a verified index.

```sh
EXPLAIN=1 bin/rails runner script/benchmark_global_search.rb
```

The [benchmark](../script/benchmark_global_search.rb) computes reference counts outside the timed calls. It compares identities, evidence, scores, ordering, totals and pagination on the first, second, middle and last pages with an exhaustive window query using the same terms and visibility rules. After an exact miss, the benchmark checks eligible name prefixes against an exhaustive ranking of that spelling scope. It follows the selected mode through pagination and sums both ranking queries for the first page. In the earlier public-only measurements, all 30 comparisons agreed. The first-page plans used the vector GIN index with no disk sorts. New York used two parallel workers. These measurements do not establish concurrent throughput.

### Relevance checks

Daisy Drake returned one Person and one 1910 appearance. Drake teachers returned three appearances with the surname Drake and occupations Teacher, Music Teacher and School Teacher.

The resident at 319 W State St in 1930 row 4805 has the middle initial E. Previously that initial matched the direction in `319 E State St`. The ordered query returns zero destinations for east and the same 16 destinations for `319 W. State Street` and `319 West State St`.

`Dai Dra` found four destinations including Daisy Drake. `Daisy Drkae` offered `Daisy Drake`, and `New Yrok` offered `New York`. On the same installation, seven warm runs per query gave median Rails service times of approximately 20, 21 and 35 ms respectively.
