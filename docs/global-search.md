# Public search across HistoryForge

Design for [issue #726](https://github.com/historyforge/historyforge/issues/726). A visitor can start with a name, address, employer or occupation on the home page, see why each record matched, and open the evidence or refine the search in the Forge. Everyone, including an administrator, searches the same **published records**. Editorial searches keep their existing permissions.

## What a match means

A document represents evidence from one source row. A result is the historical record a visitor can open. Several documents can lead to the same result. Require all terms of a text match to occur in one document. Otherwise a house number from one address and a street from another could produce a fictitious address. Keep a person's 1900 occupation separate from their 1920 appearance for the same reason.

| Source | Destination | Initial evidence | Eligibility for storage |
| --- | --- | --- | --- |
| Person | Person | Preferred five-part name, public birthplace and description | Publicly readable Person |
| PersonName | Person | One recorded spelling | Publicly readable parent |
| Building | Building | Name | Reviewed |
| Address | Building | One complete address and city | Existing parent, with review checked at query time |
| Census appearance | That appearance | Transcribed name and address, occupation, industry where recorded, birthplace | Reviewed |
| Photograph | Photograph | Caption and public description | Reviewed |

Use the [editorial name and cross-reference rules](person-name-variants.md) when showing results. A matching name row need not be a distinct alias. In the local data, 44,324 of 86,831 People lacked an exact five-part match in their name rows. Index the preferred name directly. Match full recorded spellings as the public People search does. Show only editorial cross-references and never attribute a spelling to an inferred census source. Load associated evidence only through public scopes. A Building rename should not rewrite a century of transcriptions.

A Person birthplace can be an estimate. Attribute it to the public Person page, without claiming access to the underlying transcription. Photograph location and identifier appear in reviewer metadata. Leave them and creator out of the first projection. Building descriptions use Action Text. Defer them until a plain-text projection and its write dependencies cover rich-text changes.

## Why a dedicated table

The local PostgreSQL 19 experiment compared 262,927 searchable entries across ten federal schedules, names, buildings, addresses and photographs. Seven warm, shuffled samples per query measured the first 20 ranked identities from one client. All 13 full result sets agreed on identities and scores. The document table won 11 searches. Representative medians in milliseconds follow.

| Query | Matches | Source expression indexes | Stored vectors with per-source limits | Dedicated table |
| --- | ---: | ---: | ---: | ---: |
| Daisy Drake | 2 | 1.75 | 1.02 | 0.14 |
| School teachers | 996 | 8.29 | 2.08 | 1.43 |
| Ithaca | 14,301 | 124.31 | 11.24 | 8.17 |
| New York | 106,230 | 658.60 | 61.28 | 80.82 |
| Teacher in 1920 | 265 | 1.91 | 0.41 | 1.01 |

The dedicated table added 69.5 MiB and took 2.83 seconds to build with fresh indexes. Updating 1,000 occupations took a median 73 ms including document updates, versus 27 ms without search. These are exploratory measurements. The test omitted preferred Person documents, Rails, rendering, concurrent writers and the cost of maintaining existing indexes during a rebuild. Remeasure broad queries and write stalls with the production definitions. Keep one ranked query as sources grow. Leave retired pg_search_documents rows out of this index.

The installed pg_search multisearch rebuilder uses per-record updates for conditional documents or extra attributes unless we supply a custom rebuild. We need both publication rules and a separate destination identity, plus weighted vectors. Own that projection directly so both write paths execute the same SQL.

## Storage and definition contract

Use a logged PostgreSQL table named `search_documents`. Its five required columns are `source_type text`, `source_id bigint`, `result_type text`, `result_id bigint` and `search_vector tsvector`. Use a composite primary key on source identity, a B-tree on result identity and a GIN index on the vector. A census uses the permanent CensusRegistry ID (e.g. `us_federal_1920`) for both types. Never infer a schedule from year alone. Other types use stable keys such as `person_name`. The registry maps allowed pairs to public scopes, models and routes. Reject duplicate registrations and unknown types. Constrain self-targeting documents to matching IDs and the two child types to their respective parent types. Verify referential integrity against authoritative rows during reconciliation.

Each definition returns a composable relation projecting those five columns. Use one code path for a single primary key, a batch of keys and the entire eligible relation. Keep ID selection on the source table. An empty ID set means no work. Give full rebuilds a separate explicit entry point.

```ruby
documents = GlobalSearch::Documents::Census.new(definition).documents
documents.where(id: record.id)  # Individual change
documents.where(id: ids)        # Batch
documents                       # Entire schedule
```

The writer consumes the SELECT with INSERT … SELECT. No model instantiation or second serializer. In a read-only experiment all 18,541 reviewed 1920 vectors agreed between individual lookups and a scan. PostgreSQL chose a primary key lookup for one ID and a sequential scan for the schedule.

* Build weighted vectors in PostgreSQL from explicit, qualified fields. Use simple tokenization for identity (A) and places (C), English stemming for occupation and industry (B) and descriptive prose (D). Preserve optional parts with concat_ws. Use separate vector expressions for groups with different tokenization. Normalize abbreviations symmetrically. Keep spelling suggestions separate from exact matches.
* Use an explicit field set per registered schedule. Fail when a declared field is absent. Check the public representation, including the separately published census street address. Exclude notes, private metadata, hidden supplemental answers and undecoded codes. Extend [PublicFields](../app/services/census_records/public_fields.rb) with shared declarative predicates before indexing conditional answers. Never execute arbitrary Ruby per row in a rebuild.
* Derive the list of write dependencies from projected fields, ownership keys and eligibility conditions. Skip saves that issued no relevant write. A no-op save may hold no source lock and could overwrite a concurrent update. Test dependency coverage before enabling callbacks. A link-only change to a census record should eventually cost no vector rewrite. Avoid copying linked names or existing media searchable_text, which includes notes.
* Store no rendered HTML or URLs. Resolve winners in batches by result type, using public permissions. Retain the winning source identity to explain a match. If highlighting is needed, reconstruct the allowlisted evidence for that page only. Escape all text before rendering.

## Publication and queries

Apply anonymous read policy to source rows even for signed-in writes. Separate row eligibility from schedule enablement. Keep reviewed census documents current while their schedule is disabled. Before matching, restrict the relation to an allowlist of supported public types using [PublicAccess#public?](../app/services/census_records/public_access.rb) for each schedule. The crawler flag is independent. For address hits, require the destination ID to exist in the anonymous Building read scope using a semi-join. This keeps the review decision on the parent even when review races an address insert. The internal index can contain address terms for hidden buildings, just as it holds reviewed rows from disabled schedules. Never expose raw index access. Apply both restrictions to every query including counts, vocabulary lookups and suggestions. Test disabling and re-enabling without a rebuild. A record failing the final public lookup must never be displayed. Report unexpected index drift.

Start with installation-wide discovery and label that scope. Only promise an equivalent Forge search when locality and permissions agree. For mixed queries such as “Drake teachers”, allow each term its simple or English form and require every term on one document. Restrict stemming to the fields that use it. Combining two whole-query translations can miss a name paired with a plural occupation.

Rank by best matching document per result, breaking ties by stable result and source keys. Group before paginating. Return 20 plus a lookahead, cap query length, term count and page depth, and avoid an unconditional full count. Measure ranking costs with EXPLAIN ANALYZE, particularly for broad queries. Use a transaction-local statement timeout and surface a distinct timeout error with query diagnostics. Fetching 20 rows can still require scoring 100,000 matches. Treat database errors distinctly from no matches.

For interpretation, reuse the [filter contracts](search-fields.md) and controlled vocabularies. Match explicit phrases first, bind comparisons and dates to their fields, preserve unconsumed words and show the applied criteria. For “born in Italy, immigrated before 1900”, offer birthplace = Italy and immigration year < 1900 only on schedules supporting both. Guard against unknown numeric codes. For “Italian”, offer birthplace, parent birthplace and language separately. For “school teachers”, consider occupation containing school teacher OR teacher in occupation AND school in industry. Combine evidence within one appearance. Only link to the grid when it can represent the same criteria. Keep these rules independent of document construction.

## Consistency and recovery

The proposed policy is synchronous maintenance in the source transaction. A failed refresh aborts that transaction, including an editorial save. Validate the policy before attaching callbacks. A later Person estimate correction after commit is its own transaction. It cannot roll back the earlier census edit.

1. Thin after_save and after_destroy callbacks delegate to a writer on the same connection. Project the requested identities from persisted rows. Upsert changes using IS DISTINCT FROM, and delete requested keys missing from the eligible projection. Restrict deletion to that source and those keys. A failed SELECT must abort. Test a second save, deletion and a savepoint rollback in one transaction.
2. Address saves update the result ID on reassignment. Building review changes the Building document and the live eligibility of all its addresses. No child rewrites are needed. Exercise concurrent moves, merges, review changes and deletes on separate connections before rollout.
3. [Bulk edits](../app/models/bulk_update.rb) save rows in one transaction. [Bulk review](../app/services/bulk_review.rb) locks and saves each row. [Parallel CSV import](../lib/tasks/import.rake) saves, reviews and may link a row in one transaction with PaperTrail disabled. Preserve dry-run rollback. Use normal maintenance initially. A later batch path must synchronize all affected identities before commit. PaperTrail is incomplete historical evidence and cannot drive maintenance.
4. Audit callback-free writes against the dependency list. Birth-year recalculation and association nullification do not affect the proposed text. Adding those facts later requires reviewing those write paths. Explicitly synchronize any future direct writes to indexed fields. Include restore and deployment in the operations guide.
5. Rebuild one source or the entire registry inside a transaction. First test LOCK TABLE search_documents IN SHARE ROW EXCLUSIVE MODE NOWAIT before reading sources at READ COMMITTED. Abort if another writer holds the table. Acquire the normal ROW EXCLUSIVE table lock before any incremental projection, including removal, and use a fresh statement after the lock is granted. Plain readers keep the old committed view. Writers wait before changing documents. Use plain source reads during rebuild to avoid waiting on source row locks held by writers. Measure blocking, WAL and table growth. Set bounded lock waits and abort visibly on failure. Avoid TRUNCATE and test overlapping rebuilds, edits, deletes and failure halfway through. Move to staging only if measurements warrant it.
6. Verify in a consistent snapshot with a full comparison by source identity, including missing, extra and changed destinations or vectors. Report counts and sample keys, exit unsuccessfully on drift and keep repair explicit. Independent fixtures must also assert what qualifies and what matches. Identical broken projections can pass reconciliation.
7. Deploy storage first. Drain old writers before backfilling and verifying. Expose search only after verification. Coordinate changes to definitions with a rebuild and prevent mixed writer versions from repopulating obsolete content. Disable the public entry point before rolling back to writers without index maintenance.

## Pull request sequence

Each row is a reviewable PR. Keep the public route closed through the backfill. Each source must pass the same single-row, batch, rebuild, publication and rollback checks before it participates.

| PR | Deliverable | Evidence for review |
|---|---|---|
| 1 | Read-only Census projection for registered federal schedules | Real PostgreSQL matches and exclusions, exact IDs, public field checks and identical individual and bulk output. No migration or write hooks. |
| 2 | Dedicated table, constraints, registry and set-based writer | Reject malformed keys. Insert, change, unpublish, delete and restore only requested keys. Exercise failures and nested rollback. |
| 3 | Census maintenance, rebuild and verification tasks | Real review, correction, import dry run, bulk edit and destroy. Two-connection rebuild tests, failure injection and measured write blocking. |
| 4 | Person and PersonName documents | Preferred and alternate names, nested edits, generation and merges. A repeated spelling yields one result. |
| 5 | Building and Address documents | Verify review, address history, reassignment, concurrent parent edits, merges and destruction. |
| 6 | Photograph documents and rollout instructions | Public metadata only. Verify link changes do not copy hidden terms. Rehearse backfill, verification and rollback on an installation-sized database. |
| 7 | Ranked public search service | Anonymous policy for every viewer, schedule changes, stable grouping and pagination, realistic plans for selective and broad terms. |
| 8 | Home-page form and results page | Exercise browser searches with and without a persisted CMS home page. Preserve both autocomplete widgets. Check explanations, links, narrowing, empty results and errors. |
| 9 | Forgiving text | Address abbreviations, incomplete names and bounded spelling suggestions from public evidence. |
| 10 | Structured interpretations | Resolve explicit phrases against real schedule fields. Compare IDs with the grid before offering a Forge link. |

Add narratives, audio, video and new census packs in subsequent source-specific PRs after confirming their public fields. External APIs, generated answers and a separate search cluster are outside the first release.
