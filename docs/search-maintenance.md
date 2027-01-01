# Maintaining global search documents

Census, Person, PersonName, Building, Address and Photograph saves and deletes synchronize the dedicated PostgreSQL index in the same transaction. A database error rolls back that transaction. For Census records, recorded names, street address components, work, birthplace and identity drive maintenance. Edits to unrelated fields such as notes skip the writer. A schedule participates when it has an approved [projection](../app/services/global_search/documents/census.rb).

Each public Person contributes the editorial name, birthplace and biography. Private notes are excluded. Each PersonName contributes its own spelling and points to the owning Person. Keep both sources even when the names coincide. The editorial name can be more complete than every saved variant, and legacy rows may have no primary flag. Separate documents prevent a query from combining parts of different spellings. A merge redirects retained names to the survivor. Linked Census appearances keep their own destinations.

Each Building contributes its name. Each Address contributes its house number, prefix, street name, suffix and recorded city as one document pointing to its Building. Match all terms within a single document to avoid combining different addresses. Effective years, postal codes, notes and rich-text descriptions are outside this projection.

The internal table includes unreviewed records. Use [Ranking#visible_documents](../app/services/global_search/ranking.rb) for matches, counts and suggestions. Read permissions apply to the live destination so changes to roles, ownership and review status take effect without rewriting vectors. Moving an address changes its destination in the same transaction.

Each [Photograph](../app/services/global_search/documents/photograph.rb) contributes its caption and public description. The caption preserves exact words and the description uses English stemming. A photograph without either field has an empty vector. The projection excludes dates, creator, reviewer metadata, linked records and the media search field `searchable_text`, which can include private notes. Link changes alone require no index maintenance.

All Census rows remain indexed while their schedule is disabled. Search queries must check schedule access for the visitor before using the index, including for counts and suggestions. These tasks operate on the internal table. They do not publish records or change review status.

## Deploy, restore and roll back

Keep public search closed until verification passes. Use the target installation’s Rails environment for every command. Verify that the release running the tasks matches the release handling writes.

Apply the destination migrations before starting the new writers. Finish deploying the callbacks and drain earlier web processes and imports before backfilling. Stop old maintenance jobs too. A full rebuild deletes sources unknown to that release. Before rollback, drain the new writers. Rolling back the Building destination migrations removes Building and Address documents while retaining Census and Person evidence.

For a first deployment or after restoring source data, run a full rebuild and verification. If the backup includes an index, verify it first and investigate unexpected differences before rebuilding.

```sh
bin/rails search:rebuild
bin/rails search:verify
```

### Upgrading from the public-only index

No schema migration is needed. Close search and drain old readers **before** starting any new writers. Earlier versions assumed that census and photograph documents were already reviewed. Keep search closed through a rollback too.

After switching all processes, run `bin/rails search:verify`. Expect missing documents for unreviewed census rows, buildings and photographs. Investigate other differences. Run `bin/rails search:rebuild` and `bin/rails search:verify` before reopening. After a large backfill, run `VACUUM (ANALYZE) search_documents` outside a transaction to clear pending GIN entries and refresh statistics. On the local copy this reduced the median time for the address miss `319 E State St` from 186 to 27 ms.

For rollback, stop the new writers and run the full rebuild and verification under the old code before serving searches. That removes draft vectors the prior release cannot authorize.

### Earlier upgrade to photographs

This release needs no new migration on top of Building and Address. Once all writers have switched, inspect `bin/rails search:verify`. Missing `photograph` rows are expected on first deployment. Concurrent saves may already have indexed some records. Investigate other differences before proceeding.

```sh
bin/rails 'search:rebuild[photograph]'
bin/rails search:verify
```

To roll back to the preceding release, close public search and stop new writers and maintenance jobs. Deploy the previous code everywhere. Run `bin/rails search:verify` with that code. Expect exit status 1 for extra `photograph` rows if any were indexed. Confirm those are the only differences. Run `bin/rails search:rebuild` followed by `bin/rails search:verify` on the previous release. Its full rebuild removes those derived rows and leaves the original photographs intact. That release cannot run a scoped photograph rebuild. Repeat the photograph backfill when deploying forward again.

On local PostgreSQL 19 the scoped backfill added 6,140 rows to 343,684 existing documents in about 0.4 seconds. The table and its indexes grew by about 2.9 MiB and cluster-wide WAL advanced by about 13.4 MiB during that run. Full verification took about 1.0 second. A full rebuild took about 1.3 seconds and changed zero rows. The preceding release removed exactly 6,140 rows on rollback and verified cleanly.

### Other scoped operations

To add Building and Address to an existing Census and Person index, run

```sh
bin/rails 'search:rebuild[building]'
bin/rails 'search:rebuild[address]'
bin/rails search:verify
```

Both tasks also accept `person` and `person_name` separately. To limit either operation to one schedule, use its permanent [CensusRegistry](../app/services/census_registry.rb) ID. Quote the brackets in the shell.

```sh
bin/rails 'search:verify[us_federal_1920]'
bin/rails 'search:rebuild[us_federal_1920]'
bin/rails 'search:verify[us_federal_1920]'
```

Verification compares the authoritative projection and stored documents in one PostgreSQL statement. It reports missing, extra and changed documents by source, with counts and an example source ID. An empty comparison succeeds. Differences produce exit status 1 without changing data. An unknown source or SQL error fails the command. Investigate unexpected drift before repairing it. Check for old writers, callback-free updates and changes to field definitions. Run a full check after restoring a database or removing a source, since a scoped check cannot detect orphaned source types.

Rebuild recomputes the selected projections and applies only differences, including removal of obsolete keys. A full rebuild owns the entire search_documents table. A failed rebuild preserves the previous committed state. Rebuild and verify affected sources after changing the projection. Verification detects synchronization errors. Field selection and publication rules also require independent tests.

## Operations and locking

Run maintenance outside other transactions at PostgreSQL's default READ COMMITTED isolation. Even a scoped rebuild takes a table-wide lock. If another writer or rebuild already holds a conflicting lock, the command fails immediately. Let the active transaction finish before trying again. Ordinary readers can continue using the last committed index. New index writes wait until the rebuild commits, so prefer a quiet period for a large backfill.

On one local PostgreSQL 19 installation with 136,297 reviewed rows across ten schedules, a Census-only backfill into an empty index took about 3.3 seconds. Recomputing an unchanged index took about 0.9 seconds and wrote no documents. Verification took about 0.6 seconds. Measure on the target installation before scheduling maintenance.

CSV imports using ordinary saves participate automatically, including dry-run rollback. For a callback-free edit to indexed fields, call `GlobalSearch::DocumentWriter.refresh(source_type, ids: ids)` in the source transaction while it owns the changed rows. Include deleted and newly ineligible IDs. PaperTrail does not drive the index.
