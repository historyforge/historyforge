# HistoryForge record controllers and detail caching

[Draft integration PR #789](https://github.com/historyforge/historyforge/pull/789) · Integration branch `codex/split-record-detail-controllers` · Final base `master`

## How to use this plan

Check the integration branch and merged child PRs to identify completed slices. Navigation is the first increment on the integration branch. David reviews that increment without merging #789. Keep #789 open as a draft throughout the refactor.

For each subsequent slice, start a fresh `codex/…` branch from the updated integration branch in the main checkout. Open a draft PR **back into the integration branch**. David reviews and merges each child PR. Start the next slice from the merged result. Only #789 targets master. David decides when to merge it. No worktrees, CI watching or review-status changes unless requested.

Use this handoff prompt for each Sol session.

> Read AGENTS.md and docs/record-controllers-plan.md. Implement only the next agreed slice. Inspect the current branch and existing consumers first. Preserve user-visible behavior except for decisions recorded here. Open a draft PR with --base codex/split-record-detail-controllers. Report the code removed, user workflows checked, exact local test results and any unresolved decisions. Stop for David’s review.

Keep each slice independently runnable. Split a large slice by resource, starting with People, then Buildings, then Census. Keep controller methods ordered by visibility. Add focused YARD contracts for relevant code. Keep application logic in services. Avoid moving hidden controller dependencies into another concern.

## Destination

- Main controllers own ordinary HTML record details and conventional editing. Reading show should explain what the visitor sees. Page builders assemble authorized evidence.
- Forge owns its map, JSON and embedded HTML. Grids own their search, rows, preferences and downloads. Internal JSON can move with its callers. Preserve the public API.
- Navigation resolves a search when a visitor follows a link. Locality selection belongs to the application header.
- Decide which document to render independently of cache availability. Keep full-page caching and the existing invalidation dependencies while simplifying delivery. No controller should have to coordinate generation markers or recovery.
- Keep existing public HTML URLs, canonical links, jurisdiction and year identity, access rules and grid bookmarks.

## 0 · Finish the current #789 increment

Review the actual pushed changes after Sol finishes. The earlier push at 857bd0bd still used navigation frames. Do not treat its verification report as results for the new code.

- Show Previous, Return to search and Next on ordinary record pages. Keep embedded Forge navigation separate. Remove redundant grid links where they serve the same purpose.
- On a shared page, render bare links. Carry explicit navigation from the current URL without fetching a navigation frame. Preserve nested filters and sort through Turbo back/forward. A page load should issue neither a neighbor query nor a navigation request.
- Explicit grid context wins, including an unfiltered results link. A bare link uses the remembered search for that grid, then the default order. Preserve the resolved criteria on subsequent redirects. A second tab must not change an explicit journey.
- Return to search uses the originating grid with its criteria. Translate nested navigation into the grid’s query shape and preserve results=1 for an explicit search. A bare return must allow normal restoration. RestoreAdvancedSearch skips restoration for results=1. Check Census landing versus search paths.
- Check remembered criteria against RestoreAdvancedSearch, ExtractNavigationParams and each grid’s allowed keys. Exercise sort alone, nearby Buildings and Census summary results. Do not silently turn column preferences into filters.
- Keep wraparound, unreadable-neighbor exclusion, single-result behavior, and a sensible return when the current row leaves the result set. Preserve explicit criteria through Census edit and failed save.
- Remove obsolete navigation fragments, hint cookies and snapshot code once unused. Keep locality working. Check Forge record dialogs and opening the full record. Refresh cached HTML versions when markup or referenced assets change.

Review gate: run grid_navigation, search_persistence, the three anonymous action-cache suites, anonymous Census and People browser specs, and forge_spec. Include a Buildings browser check. Verify links and destinations rather than asserting that a frame exists. Run the affected JavaScript tests. Review the diff before starting child PRs.

## 1 · Give the header one locality picker

Replace the three record-specific locality responses with one header endpoint and partial. Use the existing LocalityPicker and locality selection flow. Keep the response private and uncached. Preserve the selected label on People and lazy opening where supported. A generic picker should not fetch a historical record to list localities.

Carry a validated local return destination, including explicit navigation. Return to the full document after selection. Remove fragment routing constraints, controllers and JavaScript that have no remaining callers. Leave summary-specific selection behavior intact.

Verify switching localities, revisiting via browser history, and returning to filtered results. Check a single-locality site. A locality-scoped Building map must stay live. Check that two visitors sharing a Person or Census document see their own selections.

## 2 · Finish separating internal JSON

Inventory remaining .json, Accept-header and generated URL callers in Rails views, JavaScript, forms and tests. Record each consumer and destination in the child PR. Migrate callers with their endpoint. Remove unused detail serializers from controller paths and retire legacy Forge query dispatch once callers have moved. Keep serializers still used elsewhere.

Ordinary show serves HTML. Preserve grid JSON, autocomplete, Building update responses used by editors, Forge map/gallery/address data and Census filter metadata in the appropriate workflows. Keep unsupported formats from receiving cached HTML. Leave public API routes and response contracts intact.

Verify routing, negotiated formats, authorization, Forge dialogs and maps, grid requests and editor saves. Run public API request coverage. Check whether deployed old JavaScript needs a short transition before deleting a route. Avoid permanent compatibility code without an identified caller.

## 3 · Separate page choice from cache delivery

Start with People. Trace one hit, miss and bypass before extracting shared code. Decide the document from visitor and request facts. Today CachesDetailPage defaults public_document to cache readiness for People and Buildings. Census already makes an independent choice. Preserve intended flash, session, CSRF, metadata and locality behavior when caching is off or fails.

Keep one explicit Rails delivery path for capture, access checks, read, render, successful write and reporting. Reuse DetailPages::Cache and the existing resource cache classes. Keep HTTP concerns out of storage. Avoid a new hierarchy of controller callbacks. Make the settings refresh explicit. RecordCache.suspended? currently refreshes visibility settings as a side effect.

Preserve generation capture before loading data, current publication and record checks on hits, and the inexpensive Census review probe. Respect filtered Building evidence, locality maps, crawler variants and Census indexing headers. Keep signed-in responses private. Keep warm HEAD reads and cold HEAD non-population. Remove cache bookkeeping from unrelated endpoints where safe.

Verify cache enabled and disabled, cold and warm requests, two visitors, linked evidence edits, withdrawn review, disabled schedule, anonymous flash and failed population. Confirm a hit skips expensive page construction. Compare the existing Census benchmark on the same fixture before and after using a disposable test database. Update docs/census-detail-action-cache.md. Leave recovery policy for slice 6.

## 4 · Separate grids and directional actions

Move index/search, grid JSON, columns, restoration and CSV into each resource’s SearchesController. Move previous and next into explicit NavigationControllers if still mixed into MainController. Keep existing helpers and paths. Keep shared search construction in services and the existing SearchNavigationNeighbors query.

Decouple SearchResultNavigation from AdvancedRestoreSearch. Directional endpoints should not acquire a columns action or grid restoration callbacks. Preserve People and Buildings historical search keys currently derived from MainController.name and Census schedule-specific keys. Test with preferences and searches saved before the move. Update redirects relying on action: :index and check template lookup, authorization and CSV challenges.

Verify unfiltered and sorted grids, saved columns, explicit and remembered criteria, CSV, Census legacy redirects and schedule visibility, plus the navigation workflows from slice 0.

## 5 · Extract secondary workflows selectively

Group reviews and bulk reviews, person matching, and autocomplete by real callers. Move photo delivery out of Buildings::MainController if still present. Check who uses Census rebuild before moving it. Leave routine CRUD together. Keep form preparation and validation errors working. Extract complex Building history submission logic into a service where it simplifies the controller.

Review each moved action’s authorization, permitted parameters, CSRF behavior, redirect and failure path. Exercise editor and reviewer workflows, bulk scope, Census save-as and Building history edits. Stop when the remaining controller is easy to follow. Avoid creating a controller for every helper.

## 6 · Decide cache failure policy separately

Distinguish failed HTML population from failed invalidation after a committed edit. Population already logs and serves the rendered page. A failed invalidation can leave readable stale HTML. A check on the requested record alone may miss withdrawn linked evidence.

Trace one concrete example involving withdrawn linked evidence and inspect existing invalidation tests. Document the affected visitor, exposure window and available operational recovery. Bring David a recommendation before changing this policy. Keep the smallest safeguard justified by the evidence. Do not build a new recovery system for imagined filesystem failures. Preserve fresh visibility settings if suspension markers are removed. Update the purge and recovery documentation with the decision.

## Final review of #789

- Review the combined diff against master. Confirm no unfinished child PR is required for the branch to work.
- Run bin/check, the project JavaScript tests and Brakeman on the integrated head. Report actual results, omissions and benchmark comparison. Confirm cache version changes cover the final HTML and assets.
- Walk through anonymous and signed-in searches across all three resources, explicit and bare links, two tabs, browser history, locality changes, Forge dialogs, an edit and a review withdrawal. Check the public API and canonical HTML routes.
- Summarize remaining tradeoffs for David. He decides whether to merge #789 into master.
