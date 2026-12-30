# Maintaining global search documents

Census, Person and PersonName saves and deletes synchronize the dedicated PostgreSQL index in the same transaction. A database error rolls back that transaction. For Census records, recorded names, street address components, work, birthplace, identity and review status drive maintenance. Edits to unrelated fields such as notes skip the writer. A schedule participates when it has an approved [projection](../app/services/global_search/documents/census.rb).

Each public Person contributes the editorial name, birthplace and biography. Private notes are excluded. Each PersonName contributes its own spelling and points to the owning Person. Keep both sources even when the names coincide. The editorial name can be more complete than every saved variant, and legacy rows may have no primary flag. Separate documents prevent a query from combining parts of different spellings. A merge redirects retained names to the survivor. Linked Census appearances keep their own destinations.

Reviewed rows remain indexed while their schedule is disabled. Search queries must check public schedule access before using the index, including for counts and suggestions. These tasks operate on the internal table. They do not publish records or change review status.

## Backfill and check

Apply both destination migrations before starting Person writers. Finish deploying the callbacks and drain earlier web processes and imports before backfilling. Stop old maintenance jobs too. A full rebuild from a Census-only release would delete Person and PersonName documents. Before rolling back the migrations, drain the new writers. Rollback removes the two derived sources and retains Census documents. Use the target installation's Rails environment.

```sh
bin/rails search:rebuild
bin/rails search:verify
```

To backfill only the two new sources and check the whole index, run

```sh
bin/rails 'search:rebuild[person]'
bin/rails 'search:rebuild[person_name]'
bin/rails search:verify
```

To limit both operations to one schedule, use its permanent [CensusRegistry](../app/services/census_registry.rb) ID. Quote the brackets in the shell.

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
