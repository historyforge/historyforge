# Census registry

Issue #729 introduces a lookup boundary for the ten existing U.S. federal
population schedules (1850–1880 and 1900–1950). The internal
`CensusRegistry` holds immutable `CensusDefinition` entries, including the
record model, transcription field configuration, census reference date,
existing association name, and Rails route key. Federal callers can continue
using the year-based `CensusYears` and `CensusRecord.for_year` facades. The registry resolves model and form
configuration without changing the federal settings or database schema. An API
for external census packs is future work.

## Chronology, identity, and capabilities

- **Chronology** answers when an observation was made or how to order
  observations. Address history, age calculations, and comparisons across
  appearances use time. The census reference date is the official date as of
  which the answers were supplied. The supported federal schedules use June 1
  for 1850–1880 and 1900, April 15 for 1910, January 1 for 1920, and April 1
  for 1930–1950. [U.S. Census Bureau Census Day FAQ](https://www.census.gov/about/history/historical-censuses-and-surveys/census-programs-surveys/demographic/faq.html)
- **Identity** answers which schedule and table a record belongs to. Federal
  callers currently identify the schedule by year and identify a row by
  schedule plus its table-local ID. Before two schedules can share a year,
  callers that identify a schedule must use an unambiguous schedule key or a
  preserved federal alias.
- **Capabilities** describe what a schedule supports, such as a relationship
  to head field, a page side, supplemental lines, or a demographic facet.
  Derive a capability from the form or model where it is already represented.
  Give a schedule an explicit capability when its behavior lacks a reliable
  field or model contract. Evaluate site settings, authorization, and
  record visibility separately for each operation.

## Current dependencies

| Area | Current use and migration boundary |
| --- | --- |
| Associations | `Person`, `Building`, `Locality`, and `User` declare federal `census1850_records`-style associations. Preserve the inverses, nullification, and creator foreign key. Person membership scopes, building resident SQL, locality transcription counts, and creator activity additionally depend on federal association, column, or table names. Use definition metadata to obtain association and model names before generalizing these queries. |
| Routes and URLs | Census requests resolve `/census/:jurisdiction/:year` through `CensusRegistry.for_jurisdiction`. Rails polymorphic helpers use the model’s existing route key. Old year-only routes supply the federal jurisdiction to the same lookup. |
| Access | `CensusAccess`, `Setting`, `Ability`, and `CensusYears.visible_to_user` participate in access decisions. Public and private availability use `enabled_public_<year>` and `enabled_private_<year>`; `add_buildings_<year>` controls a transcription action. Record permissions and review scopes still apply after a schedule passes visibility checks. Navigation, buildings, people, Forge, and public detail caching also consume visibility. |
| Coverage | `CensusCoverage` validates and uniquely stores locality plus `census_year`. `LocalitiesController` uses the year for defaults, counts, and editing. `CensusCoverageImporter` uses it in validation and CSV templates. `CensusSummaries::CoverageAggregation` uses the coverage in summary reports. Carry schedule identity through the storage and CSV format together when expanding coverage. |
| Bulk updates and traveling links | `BulkUpdate` stores jurisdiction, year, and search criteria, with polymorphic row targets in `BulkUpdatedRecord`. Both schedule fields scope every lookup. Search tokens use the permanent census ID, and year-only bulk tokens from open forms resolve to the federal census. `TravelingLink` uses the permanent census definition ID and Census row ID in forms and session selections, then checks visibility and linking permissions. Obsolete year-only traveling selections must be selected again. |
| Jobs and callback consumers | `MatchCensusToPersonRecordJob` accepts `(year, id)` and can run after the deploy that enqueued it. Preserve decoding of that payload. The record model and detail cache services also drive person evidence refresh and public cache invalidation. Include indexing and cache tasks in the compatibility check. |
| Search, HFQL, and Forge | `CensusRecordSearch` combines a model and form configuration. `CensusFiltersGenerator` and the search views expose field and operator choices to the JavaScript HFQL adapter. Forge uses the registry census ID to select filters, map results, and residents. Year-only Forge links and preferences refer to the federal census. `PersonSearch` also exposes federal `census<year>` columns. Audit externally visible query fields, URL parameters, and client payloads when expanding the schedule selector. |
| Statistics and demographics | `CensusStats` and `OperatorCensusActivity` enumerate federal years. `CensusSummaries::YearNavigation`, `Report`, `Split`, `CsvExport`, and `CensusFacet` depend on field and coverage availability. A schedule can participate in navigation, counts, or demographic splits according to the requirements of each feature. |
| People and evidence | `People::LikelyMatches`, its household and surname services, `MatchingDiagnostic`, `Merge`, and `MergeEligibilityCheck` inspect appearances across federal schedules. Decide which schedule combinations can coexist on a person before changing duplicate detection. `People::LoadCensusEvidence`, `CensusEstimates`, and `CensusSummary` need chronology plus field-specific evidence. `CensusRecords::BirthYearEvidence` uses the reference date for infant ages and separately handles the 1900 recorded birth year. `BuildAddressHistory` and `AddressHistoryFromLocalityStreetRenumbering` traverse later appearances. |
| Transcription | `CensusRecords::MainController`, `CensusFormGenerator`, `CensusFieldListGenerator`, `CensusFormFieldConfig`, and `NextCensusRecordAttributes` resolve fields, validations, and next-line defaults. Federal model subclasses and form field classes encode schedule-specific behavior such as 1950 supplemental lines and occupation code validation. Preserve these class contracts as lookup changes. |
| Imports, seeds, and vocabulary | `lib/tasks/import.rake` resolves the table by year and maps CSV labels with `DataDictionary`. `config/census-dictionary.json`, census locale files, `Vocabulary`, `VocabularyValidator`, and `Term` encode federal fields or code lists. `db/seeds.rb` creates the federal settings and `InstallationBootstrap` drives setup. `lib/tasks/ipums.rake` includes a 1910-specific workflow. Keep historical import mappings, validation, and settings defaults stable as new definitions are introduced. |

Persisted references need particular care because existing deployments already
contain them. Preserve the federal census tables and their primary keys,
Rails class names in PaperTrail versions, flags, audit logs, bulk update
targets, and search documents. Preserve locality coverage rows, bulk update
years and criteria, and setting names. Treat sessions, queued job
arguments, and bookmarked search and detail URLs as references that may
outlive a deployment too.

## Record URLs

Census detail URLs use `/census/:jurisdiction/:year/:id`, and Census search and
summary URLs use `/search` and `/summary` after the jurisdiction and year.
The router redirects legacy HTML GET and HEAD requests to the new paths with
their original query string. The destination checks census visibility and
record permissions. Legacy JSON reads and transcription submissions remain
routable. CSV download links open the challenge at the current URL. Existing
federal settings and stored search years continue to use the legacy federal
definition.

Census detail URLs use a numeric record ID. The canonical URL in page metadata
and published evidence uses the registry jurisdiction and year.
The [public census representation](public-census-records.md) uses the same
identity for HTML, JSON-LD, API discovery, and sitemap URLs.

## Migration sequence

1. Register federal definitions and retain the year-based entry points.
   Verify that every legacy year resolves to the same model, form configuration,
   association, and route. Keep reference dates in one place and check
   infant evidence at year boundaries.
2. Replace class and table-name inference in callers with definition lookups,
   subsystem by subsystem. Exercise federal record search and CSV, transcription,
   record linking, and demographic summaries through their normal entry points.
3. Move association traversal, visibility, and feature participation to
   definition-aware callers. Preserve Rails association behavior and isolate
   chronology comparisons from identity tests in matching, merging, address
   history, and evidence.
4. Introduce schedule-aware reference formats where a federal year is
   currently stored or transmitted. Add compatibility reads before new writes
   for coverage, bulk updates, sessions, jobs, and search links. Verify existing
   federal URL helpers, settings, and persisted references during that rollout.
5. Exercise a second schedule with the same year end to end before exposing
   any pack API. Verify that transcription, lookup, visibility, search,
   evidence, and coverage resolve independently for the two schedules.
