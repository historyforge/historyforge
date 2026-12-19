# Public Census detail invalidation

The canonical anonymous HTML document uses the same show template for 1850, 1860, 1870, 1880, 1900, 1910, 1920, 1930, 1940 and 1950. Its year-specific form definitions supply the fields, labels, historical context and illustrations. The controller continues to render and authorize these pages on each request.

## Dependency graph

An arrow points from the data that changes to the Census detail documents that expire.

| Dependency | Affected documents |
| --- | --- |
| Census row, including its transcription, notes, scope, association links and review status | → Its own year and record ID on save, touch or destroy. |
| Reviewed household peer | → Reviewed Census rows in that year whose family lookup includes the peer. The table shows name, sex, formatted age, occupation and, from 1880, relationship to the head. Sheet order also affects the table. The lookup requires matching locality, family and enumeration district where present. A reader with a building or dwelling requires the corresponding peer value to match, while a reader without one leaves that field unrestricted. Inserts, removals, review transitions and moves expire the readers of the applicable old and new states. |
| Linked building and addresses | → Reviewed rows linking to the building. The building's public review status and name determine the rendered link. The address list determines whether the original Census address is shown separately. An address moved between buildings can affect both sets. A building deletion clears links in bulk and can change household membership, so a deletion expires all years. |
| Linked person | → Rows whose person link changes or is cleared. The detail HTML contains a fixed-label link to the person's ID when public People access is enabled. The person's name, description, dates, media and other Census appearances appear on other pages. A person deletion expires all years because dependent links are cleared in bulk. |
| Locality | → Rows linking to that locality when its short name changes. The short name appears in the location card and description. Creation and deletion expire all years because the presence of the header locality frame depends on the number of localities, and deletion clears links in bulk. The separate locality response supplies the current choices, order and selection. |
| Public Census year settings | → All years. The changed setting gates access to its year and changes the Data menu on every detail page. |
| Public People access, document menu title and legacy analytics setting | → All years through the body or shared layout. |
| CMS page attached to `CensusRecords::MainController#show`, and its widgets | → All years. The wrapper can contribute page metadata, title, markup, and supplemental text or media widgets. Moving a wrapper or widget can affect its former page. An unpublished wrapper is omitted from public documents. |
| Release assets, form definitions, translations and environment configuration | → All years on a deployment or configuration change. This includes the canonical origin, mount path, asset manifest, analytics and Airbrake configuration. |

The shared layout and show partials exclude editor controls, flag resolutions, staff match suggestions, user history, traveling links, alerts and CSRF tokens from the canonical anonymous document. The private navigation and locality frames have their own request lifecycles. Linked person and building media and narratives, building annotations and map data, coverage records, and controlled vocabulary administration do not supply the standard Census detail markup. The Census record's own notes do.

## Expiration contract

`CensusRecords::DetailPageCache` identifies the document by installation and canonical Census route, such as `/census/1910/123`. Installation uses `BASE_URL` when configured and the database endpoint and name otherwise. The interface expires one record, a collection of IDs in one year, an entire year, or all canonical Census details for the installation. A Census record also exposes `expire_public_detail_page`.

Expiration deletes only the relevant generation keys from the Rails cache. Record, year and whole-installation generations are independent. Any missing marker gets a fresh value. The future Rails cache consumer must capture the generations before loading the page or its authorization state, and use that same version for reads and writes. This keeps an in-flight render from making an invalidated generation current again. It must use a shared store across web, job and maintenance processes, expire HTML entries on a bounded lifetime, and bypass serving cached HTML if it cannot establish current cache state. Deployment should advance the release cache namespace or expire all detail generations for changes to assets, templates or environment configuration. A future file-backed implementation can use the same expiration entry points and must coordinate purge and in-flight publication before serving files directly.

Record changes schedule expiration with Active Record after-commit callbacks. Household and association expiration targets the cache directly and does not touch Census rows. Capturing household transitions at each save preserves the old and new groups even when the same row is saved multiple times in a transaction. Neither a rollback nor an import dry run expires documents.

## Write-path audit

- Bulk transcription updates save each Census row inside the update transaction. Bulk review calls the regular model review path. CSV import and parallel import save and review individual rows. These writes use the commit callbacks, including rollbacks after a failed bulk update.
- Person generation, controller reconciliation, and person and building merges save the Census links through Active Record. The building merge also saves or destroys individual address rows. Existing target rows are invalidated when their displayed building name or address set changes. A person merge changes source rows’ links and also expires all years when it destroys the source.
- The legacy `MatchCensusToPersonRecordJob` uses `update_column` to link a Census row and explicitly expires that row after commit. Rails' dependent nullification during person, building and locality destruction is covered by the parent hooks.
- `people:recalculate_birth_years` and `people:mark_legacy_death_years_exact` write derived Person fields that are absent from Census detail HTML. IPUMS tasks write matching metadata. Index rebuilds update search documents, and building history's bulk unlink updates transition fields. None of these writes changes the detail document.
- For ad hoc SQL, callback-free corrections, data restores or external bulk loads that affect displayed records, run `bin/rails census_detail_cache:expire` after the write commits. Set `YEAR` only if every affected page belongs to that year. For direct changes to settings or CMS action assignments, also refresh their lookup caches before permitting cached delivery. Code adding a callback-free write should schedule the appropriate expiration at its transaction boundary.
