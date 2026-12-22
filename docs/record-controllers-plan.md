# HistoryForge record controllers and detail caching

[Draft integration PR #789](https://github.com/historyforge/historyforge/pull/789) · Integration branch `codex/split-record-detail-controllers` · Final base `master`

## Where we’re going

**A reader should be able to open a historical record on its own. A developer should be able to understand that page on its own, too.**

Today, changing a record page can require tracing grid callbacks, saved searches, Forge response formats, locality loading and cache state across several controllers and concerns. We want a developer adding a source to a Person page to start with `People::MainController#show`, follow `People::BuildDetailPage` to the evidence and view, and see which edits expire that evidence. They should be able to leave search restoration, map requests and cache recovery alone.

### One record, two readers

Imagine two anonymous readers opening the same reviewed 1910 Census record. One came from a search for Smith households ordered by street. The other followed a link from a family history site. Both can read the same historical document. Their next steps may be different.

1. **Open the record.** Rails checks that the schedule and record are still public, even on a cache hit. The same shared HTML can serve both readers. A miss builds the authorized evidence and renders the page. Disabling caching should leave the reader’s experience intact.
2. **Follow the search.** The first reader’s URL carries the grid criteria. Next follows the street order and Return to search reopens those results, even after a different search in another tab. The second reader’s bare links use a remembered search or the default grid. Opening the record requires no neighbor lookup or request for replacement links.
3. **Change locality.** The header owns the selection and returns the reader to the record. When locality changes the evidence or map itself, as on a scoped Building page, Rails renders that page live.
4. **Edit the evidence.** An authorized editor gets a live page with editing controls. Committed changes expire affected public documents. If review is withdrawn, the next direct request must deny public access even if an old copy survives.

The distinction to carry through every slice is whether a value changes **what the reader can see on this record** or **where the reader goes next**. A Building resident filter can change the page. A grid sort changes the journey. Keep the latter out of shared HTML and its cache key.

### Where a change belongs

| When changing… | Start here |
| --- | --- |
| The ordinary HTML record or its editing forms | The resource’s `MainController`. Keep conventional CRUD together. Follow the page builder, view model and template for historical content. |
| The map, an embedded record or a gallery | `Forge` controllers and views. Reuse authorized evidence and content partials where they match. Give the embed its own layout and actions. |
| Results, columns, saved searches, row JSON or downloads | The resource’s `SearchesController` and search services. The grid defines the criteria a result link carries. |
| Previous, Next or Return to search | Navigation links and directional actions. Use the grid’s criteria and ordering. Let the grid restore a bare return. |
| The locality menu | The application header and one picker endpoint. |
| Whether a document can be shared | Explicit request and access rules for that resource. Keep genuine differences between Census, Buildings and People visible. |
| How shared HTML is served or expired | One Rails delivery path for HTTP behavior, resource caches for identity and dependencies, invalidation services for committed writes. |

All internal JSON callers live in this app. Move each endpoint with the workflow that uses it. External clients use the public API. Preserve existing public HTML URLs, canonical links, jurisdiction and year identity, access rules and grid bookmarks.

### How to judge an extraction

Ask which decisions the original controller can now forget. Moving methods into a concern that silently installs actions, depends on callback order or expects a collection of private hooks leaves the same problem for the next developer. Prefer a small explicit call. Share code once the common behavior is clear.

For an unusual failure, name a concrete HistoryForge event, who is affected, and what they would see. Protect access and prevent visitors from receiving each other’s data. Weigh the cost of an occasional live render or an operator repair before adding persistent state and recovery logic. Slice 6 applies that test to cache suspension.

## How to use this plan

Check the integration branch and merged child PRs to identify completed slices. Navigation is the first increment on the integration branch. David reviews that increment without merging #789. Keep #789 open as a draft throughout the refactor.

For each subsequent slice, start a fresh `codex/…` branch from the updated integration branch in the main checkout. Open a draft PR **back into the integration branch**. David reviews and merges each child PR. Start the next slice from the merged result. Only #789 targets master. David decides when to merge it. No worktrees, CI watching or review-status changes unless requested.

Use this handoff prompt for each Sol session.

> Read AGENTS.md and docs/record-controllers-plan.md. Implement only the next agreed slice. Inspect the current branch and existing consumers first. Preserve user-visible behavior except for decisions recorded here. Open a draft PR with --base codex/split-record-detail-controllers. Report the code removed, user workflows checked, exact local test results and any unresolved decisions. Stop for David’s review.

Keep each slice independently runnable. Split a large slice by resource, starting with People, then Buildings, then Census. Keep controller methods ordered by visibility. Add focused YARD contracts for relevant code. Keep application logic in services. Avoid moving hidden controller dependencies into another concern.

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
