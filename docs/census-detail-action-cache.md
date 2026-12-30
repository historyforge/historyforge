# Anonymous detail-page action caches

The cache stores complete public HTML documents in Rails FileStore and their generation markers in PostgreSQL. A hit skips the show template and application layout. The full record includes Previous, Return to search, and Next. The public header shows `Localities` and loads the visitor's options from a private, uncached endpoint when the menu opens. Signed-in pages render the picker and current label with the document.

The [Rails action-caching gem](https://github.com/rails/actionpack-action_caching) supports full HTML caching and an uncached layout option. HistoryForge uses a controller-level equivalent to bind reads and writes to the same generations and check publication settings before delivering stored HTML.

`CachesDetailPage` handles the HTTP response. `DetailPages::Cache` handles HTML, `DetailPages::Generations` manages the PostgreSQL markers, and `DetailPages::Invalidation` reports errors when those markers cannot be expired. `CensusRecords::DetailPageCache` supplies the Census identity and expiration scopes. Census document eligibility and access checks live in `CensusRecords::MainController`, and reverse dependencies live in `CensusRecords::DetailPageDependencies`.

## Request paths

- **Hit.** Rails routes the request, checks the session and captures the cache generations. The request checks publication settings, including year access, from the normal shared settings lookup. With warm settings, each warm GET or HEAD issues one indexed query against `detail_page_generations` for the complete set of markers. Census uses four markers. People and Buildings each use two, one for the installation and one for the record. If the schedule is public and the cache generation is current, the action returns the stored HTML without querying the Census row, peers, linked people or buildings, addresses, or localities. The response uses `Cache-Control: no-store` so browser and proxy copies cannot bypass Rails' access checks.
- **Miss.** The show action loads and authorizes the Census row and uses the existing template and layout. It writes the completed HTML after successful rendering. The captured generations are used for the write even if a concurrent edit advances them, so later requests reject the old version. Concurrent cold renders may duplicate work. A late write can cause another miss for a freshly rendered page.
- **HEAD.** A warm HEAD request uses the same cached document and publication checks as GET. Rack omits the response body. A cold HEAD follows live rendering without writing HTML or generation markers.
- **Bypass.** Authenticated requests and explicit locality selections render live. The public layout omits session alerts across all three resources. Forge embeds have separate endpoints. The canonical, slugged, and explicit HTML routes share the same public document. Authorization failures, redirects, missing records and unsuccessful renders produce no cached HTML. A GET can create markers before the record lookup.

The key includes the installation, canonical route, Census HTML cache version, URL origin, mount path and locale. Each document captures four generations for its installation, year, schedule, and record. Committed changes to the record, household peers, linked data and global layout dependencies expire the affected generations. Settings that change the shared Data menu, analytics or person visibility expire all years. See the [dependency graph and write audit](census-detail-invalidation.md).

Bump `HTML_CACHE_VERSION` in `CensusRecords::DetailPageCache` in the same PR as a code change that makes previously rendered anonymous Census detail HTML stale. Check the detail templates, field definitions, helpers, translations and shared layout.

All three detail caches include a digest of the asset paths resolved by Rails for the anonymous layout. A changed application or Bootstrap bundle, map script, worker or header logo automatically gives the next release a separate HTML key. An unrelated bundle change leaves warm pages available. Precompiled deployments compute the digest on first use in each web process. Keep `DetailPages::LayoutAssets::FILES` in sync when adding or removing local assets in the layout. Changes to the contents of those files alone need no manual version bump. Changes to HTML or external resource URLs still require a bump for each affected record type.

## How the response format selects the cache path

People, Building, and Census detail actions use `serve_detail_page` to negotiate HTML and deliver the document. Unsupported formats receive an empty HTTP 406 before record lookup or cache reporting. Forge has dedicated Building and gallery JSON URLs, and the public APIs have their own paths under `/api/v1`.

`request.format` gives the first MIME type in Rails' request preferences. `respond_to` also takes the formats offered by the action into account.

| Accept header on a suffixless detail URL | Detail response |
| --- | --- |
| `text/html` | HTML |
| `*/*` | HTML |
| `application/json, text/html;q=0.8` | HTML |
| `application/json` | HTTP 406 |

Forge serves embedded People, Census, and photograph detail at dedicated `/forge` URLs with their own layout. These views share record content with the public detail views and render live. The shared header picker returns the visitor's menu without loading the record. It opens the full record after a locality change and keeps explicit grid criteria in the return URL.

People, Building, and Census detail pages share one navigation bar. Public documents use bare links to the three navigation routes even when caching is disabled. The browser copies explicit grid filters and sort from the record URL when present. Previous and Next look up the adjacent record on click and use the remembered search for bare links. Return to search sends explicit criteria to the grid, or opens the grid normally so its search restoration can run.

## People detail pages

The same switch covers canonical anonymous Person HTML. Direct links, explicit HTML URLs, and links carrying grid navigation share the cached document. People uses the public layout for ordinary anonymous requests even when caching is off or storage fails. The locality label and menu load separately on sites with more than one locality, so visitors with different selections can share the same HTML.

The shared delivery path negotiates HTML before looking up the Person. It returns an empty 406 for unsupported formats. A warm hit uses the shared publication settings snapshot and skips querying the Person, loading census evidence and rendering the layout. Signed-in requests and explicit locality changes render live with the visitor's session. Forge embeds render independently with `Cache-Control: no-store`.

Committed changes to Person data, census households, publication settings, linked buildings, and media invalidate affected pages. Building review changes expire residents with reviewed Census appearances and people linked through narratives. Address edits change the building labels on narratives, while Census appearances use the transcribed address. Name and sex changes expire household readers. Deletions capture affected links before Rails clears them and expire pages after commit. `people:recalculate_birth_years` expires a Person page when it successfully writes a changed estimate. Use `bin/rails people_detail_cache:expire` to expire all Person pages. Bump `People::DetailPageCache::HTML_CACHE_VERSION` for changes to its rendered HTML.

## Building detail pages

Buildings uses the same HTML delivery path as People. The full public Building page uses the same layout with caching on or off. JavaScript mounts MiniForge in place of the nearby building links. Readers without JavaScript and self-identified crawlers keep those links. The client skips the map bundle on MiniForge-only pages for recognized crawler user agents. Explicit HTML URLs, links from the grid, and different user agents can share one cache entry. A selected locality changes the map, and a Census selection can filter the residents shown. These pages render live, as do pages with signed-in controls or an explicit locality change. On public Building pages the locality menu loads when the dropdown opens.

The shared delivery path returns an empty 406 for unsupported detail formats. Forge Building JSON and the gallery use their own endpoints. A warm HTML hit uses the shared publication settings snapshot and skips querying the Building.

Census edits invalidate the building at the old and new address links and any split or combination pages that can show those residents. Media links and edits expire associated pages. Building and address writes expire the affected records and relevant split and combination links. A changed public marker expires candidate maps within the display radius of its old and new locations. The reverse lookup has no five-marker limit because the nearest-neighbor relationship is asymmetric. Locality renames expire buildings in the locality and people with Census appearances there. Creating or deleting a locality can change the shared picker. Those operations, shared publication settings, and map-overlay changes still use the installation-wide generation.

Use `bin/rails buildings_detail_cache:expire` to expire all Building pages. Bump `Buildings::DetailPageCache::HTML_CACHE_VERSION` for changes to its rendered HTML.

## Rollout, purging and recovery

- Enable Census, People, and Building detail-page action caching together with `HF_ACTION_CACHE=1`. Unset the flag or set it to `0` to disable all three. If an installation used `HF_CENSUS_ACTION_CACHE`, rename it to `HF_ACTION_CACHE` when deploying this change.
- Production Rails explicitly uses FileStore. Its default directory is `/app/storage/rails-cache` in the Docker image, or `storage/rails-cache` under the application root. `HF_RAILS_CACHE_DIR` overrides the path. All Puma workers, application instances and maintenance processes for an installation must see the same directory. On Dokku, use the persistent `/app/storage` mount with application UID/GID 32767. Multiple hosts need the same storage and atomic file rename support.
- After expiration the nightly cleanup measures allocated disk blocks for the shared FileStore entries and their directories. Above 3 GiB it first evicts detail documents with a retired generation, obsolete layout asset digest or obsolete family HTML version, then other entries including sitemaps, until estimated usage reaches 2.5 GiB or less. Each group is ordered by oldest write. Reads do not refresh modification times. Separate site lookups and live PostgreSQL markers are unaffected.
- On overflow only, a PostgreSQL cursor reads live generation UUIDs in batches of 4,096. The sorted snapshot uses 16 bytes per marker plus buffer overhead and closes before scanning the entries. One missing UUID in a recognized People, Building or Census version proves that version cannot be served again. The trailing settings digest is not a generation. This check never creates or renews a marker.
- Cleanup rejoins split FileStore keys to compare the trailing asset digest and the People, Building or Census HTML version with the running release. Opaque hashed filenames and unrecognized formats receive ordinary age priority.
- Dokku runs `bin/rails census_detail_cache:mark_deployment` after migrations and seeds. Other rolling deployments should run the same task on the shared FileStore just before switching traffic. For 15 minutes after that marker is written, or while a file is less than 15 minutes old, cleanup protects release mismatches from eviction unless a generation has also retired. This can leave usage above target until the next nightly run. The grace period never changes which documents Rails serves.
- The nightly target is approximate during concurrent writes. Cleanup skips files written since the snapshot started, rechecks file identity before eviction and restores a racing replacement unless a newer write already exists. Changes to generations after the snapshot are picked up on the next overflow run. The system `sort` uses temporary disk space for file metadata. Check the `FileStore cleanup` log for bytes after expiration, total evictions, the invalidated subset and estimated bytes remaining.
- Monitor `X-HistoryForge-Detail-Cache` on People, Building, and Census detail URLs for `HIT`, `MISS`, `BYPASS` and `ERROR`. FileStore errors and marker query timeouts trigger live rendering. PostgreSQL must be available for normal operation. Invalidation errors log the affected cache and the failure.
- Run `bin/rails census_detail_cache:expire` to expire all Census pages. Use `YEAR=1910 bin/rails census_detail_cache:expire` to expire all schedules for that year, or `YEAR=1910 JURISDICTION=us bin/rails census_detail_cache:expire` to expire one schedule. The People and Buildings tasks shown above expire their whole cache. The tasks exit with an error if they cannot expire the generation.
- Public HTML has a one-week retention limit for disk management. PostgreSQL markers expire after two weeks, regardless of how often they are read. A missing HTML file only requires rendering that page again. A missing or expired marker gets a new UUID on GET, so no older HTML can match it. Dokku runs `bundle exec rails census_detail_cache:cleanup` daily at 3:00 a.m. in the host time zone. The task deletes expired marker rows, then reclaims expired entries throughout the shared FileStore, including old HTML versions and legacy marker files. On other deployments, schedule `bin/rails census_detail_cache:cleanup` nightly in the same production environment. A manual purge deletes the selected markers immediately. The next GET replaces the HTML or cleanup eventually reclaims it.

### Deployment and recovery

Run the migration before starting the new code. The empty marker table makes the first visit to each page a miss. There is no backfill. Legacy marker files age out over the next two weeks. Keep HTML storage shared across web processes and use the same writable PostgreSQL database for all marker reads and writes.

Avoid concurrent edits during the cutover between marker stores. After a database restore or a rollback across this change, run the following with the serving release before reopening traffic. A restore can bring back older UUIDs, and the old release only knows about file markers.

```sh
bin/rails census_detail_cache:expire people_detail_cache:expire buildings_detail_cache:expire
```

Cache timing depends on callback completion. A visitor request already in flight can complete on the state it observed before a concurrent edit, and there is a short interval between commit and after-commit invalidation. If invalidation fails, the edit still commits and readable stale HTML can be served until a generation changes or the HTML expires. Deletes and merges expire the affected detail pages after commit. If expiry fails, the old URL can still serve cached HTML until the cache is purged or the entry expires.

When invalidation fails, resolve the error and run the corresponding expiry task above. Verify a fresh `MISS` and current page content at the affected URLs. If visitors must see the edit immediately, set `HF_ACTION_CACHE=0` for all web processes until expiry succeeds. Callback-free edits still require an explicit purge. Old suspension settings rows are inert.

An Nginx-served HTML cache would need independently enforced public access checks and a coordinated way to retire files before it can bypass Rails. It would also need a routing policy for signed-in users, filtered requests and the locality picker. Rails FileStore serializes cache entries and does not expose them as static HTML files.

## Local development

Run `bin/rails dev:cache` if `tmp/caching-dev.txt` is absent, set
`HF_ACTION_CACHE=1` in the Rails server environment, and restart the
server. Development uses FileStore while that marker exists. Run
`bin/rails census_detail_cache:expire` to refresh cached HTML after local template
changes. Open a canonical Census record in a signed-out browser
to check for `MISS` followed by `HIT` in the response header. Use a GET request
when testing with curl.

## Local measurements

The benchmark used a local PostgreSQL test database, a real FileStore, and 24 timed Rack requests per scenario. The 1940 fixture had ten reviewed household members, a linked person, a reviewed building and address, and two localities. All anonymous scenarios returned identical 40,009-byte HTML. View timings are inclusive and overlap. CPU is per-thread time, measured serially. A separate in-process load run used four concurrent Rails clients and 100 requests per run. Uncached delivery sustained 94–95 requests per second, and warm FileStore delivery sustained 710–763. Both measurements use local PostgreSQL and storage. They do not model production network latency or Puma saturation.

| Scenario | Request ms | SQL queries | SQL ms | Show template ms | Layout ms | Ruby allocations | CPU ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Uncached anonymous | 11.27 | 7 | 1.20 | 7.38 | 8.67 | 23,256 | 10.25 |
| Cold cache miss | 14.22 | 8 | 1.50 | 7.19 | 8.46 | 24,765 | 13.00 |
| Warm cache hit | 2.05 | 2 | 0.49 | 0 | 0 | 1,979 | 1.60 |
| Authenticated bypass | 18.52 | 18 | 2.79 | 11.62 | 14.62 | 33,843 | 15.92 |
| Warm cache hit in #759 | 5.21 | 9 | 1.55 | 0 | 0 | 5,195 | 3.82 |

These measurements predate schedule-scoped expiry and the removal of per-hit record and settings queries. In this fixture the warm path used about 82% less wall time and 91% fewer Ruby allocations than rendering uncached. FileStore held 6,825 bytes across four files for the cached page and its three generation markers. #759 used 6,591 bytes for one HTML file in the same fixture. Filesystem block allocation varies by filesystem.

To reproduce the four current scenarios against a disposable schema-loaded PostgreSQL test database with compiled assets, run the following command.

```sh
RAILS_ENV=test DATABASE_URL=postgresql:///historyforge_benchmark_test \
  bin/rails runner --skip-executor script/benchmark_census_detail_cache.rb
```
