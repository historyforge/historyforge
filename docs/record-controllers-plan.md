# HistoryForge record controllers and detail caching

[Draft integration PR #789](https://github.com/historyforge/historyforge/pull/789) · Integration branch `codex/split-record-detail-controllers` · Final base `master`

## Where we’re going

**A reader should be able to open a historical record on its own. A developer should be able to understand that page on its own, too.**

Today, changing a record page can require tracing grid callbacks, saved searches, Forge response formats, locality loading and cache state across several controllers and concerns. We want a developer adding a source to a Person page to start with `People::MainController#show`, follow `People::BuildDetailPage` to the evidence and view, and see which edits expire that evidence. They should be able to leave search restoration, map requests and cache recovery alone.

### Option C · A hybrid backend for frontend (BFF)

**Organize Rails pages around resources, frontend endpoints around their consumers, and shared services around application rules.** HistoryForge remains one Rails application. AgGrid and the Forge each have a backend tailored to their UI within that application. Both can call the same Ruby services as the HTML controllers. There is no need for a separate deployment or an HTTP hop between controllers.

The grid is how readers browse a collection. Visiting `/people` is still the RESTful People index. The browser makes several requests over the course of that visit, each with a distinct job.

1. **Open the list.** `People::MainController#index` authorizes browsing, restores the reader’s search and column preferences, and renders the HTML page with the configuration AgGrid needs to start.
2. **Load rows.** `People::GridController` authorizes the request, translates AgGrid’s requested range and sort into a search, and returns rows with record links. Scrolling should never replay index redirects or rewrite the remembered search.
3. **Use the results.** Navigation and CSV export apply the same visibility, filters and ordering to the full result set. They do not need AgGrid’s row format or current page. A different grid widget should leave those rules intact.
4. **Open a record.** `People::MainController#show` renders the full HTML detail. When the Forge opens that person in a dialog, `Forge::PeopleController#show` uses the same authorized evidence with the embed’s layout and controls.

Apply this division to Buildings and Census too. Keep Census’s distinct landing and filtered HTML search URLs. Each entry point checks access independently. Share the rules for which records match and who can read them. Keep the response shape local to each consumer.

### One record, two readers

Imagine two anonymous readers opening the same reviewed 1910 Census record. One came from a search for Smith households ordered by street. The other followed a link from a family history site. Both can read the same historical document. Their next steps may be different.

1. **Open the record.** Rails checks current schedule visibility on cache hits. Saves and deletions expire the record generation, and live renders check record access. The same shared HTML can serve both readers. A miss builds the authorized evidence and renders the page. Disabling caching should leave the reader’s experience intact.
2. **Follow the search.** The first reader’s URL carries the grid criteria. Next follows the street order and Return to search reopens those results, even after a different search in another tab. The second reader’s bare links use a remembered search or the default grid. Opening the record requires no neighbor lookup or request for replacement links.
3. **Change locality.** The header owns the selection and returns the reader to the record. When locality changes the evidence or map itself, as on a scoped Building page, Rails renders that page live.
4. **Edit the evidence.** An authorized editor gets a live page with editing controls. Committed changes expire affected public documents. If review is withdrawn, the next direct request must deny public access even if an old copy survives.

The distinction to carry through every slice is whether a value changes **what the reader can see on this record** or **where the reader goes next**. A Building resident filter can change the page. A grid sort changes the journey. Keep the latter out of shared HTML and its cache key.

### Where a change belongs

| When changing… | Start here |
| --- | --- |
| The HTML collection, record or editing forms | The resource’s `MainController`. Keep `index`, `show`, `new`, `create`, `edit`, `update` and `destroy` together. Restore searches on HTML list visits. |
| The map, an embedded record or a gallery | `Forge` controllers and views. Reuse authorized evidence and content partials where they match. Give the embed its own layout and actions. |
| AgGrid rows, column changes and refinements | The resource’s `GridController` and grid translator. Use shared criteria when building result links. |
| Search semantics and historical evidence | Resource search services and page builders. Keep UI-specific request parsing and serialization at the edges. |
| CSV downloads | The resource’s `ExportsController` and existing verification and CSV services. |
| Previous, Next or Return to search | The resource’s `NavigationController`. Let the HTML index restore a bare return. |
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
- Remove obsolete navigation fragments, hint cookies and snapshot code once unused. Keep locality working. Check Forge record dialogs and opening the full record. Defer HTML version changes to the final review of #789.

Review gate: run grid_navigation, search_persistence, the three anonymous action-cache suites, anonymous Census and People browser specs, and forge_spec. Include a Buildings browser check. Verify links and destinations rather than asserting that a frame exists. Run the affected JavaScript tests. Review the diff before starting child PRs.

## 1 · Give the header one locality picker

Replace the three record-specific locality responses with one header endpoint and partial. Use the existing LocalityPicker and locality selection flow. Keep the response private and uncached. Preserve the selected label on People and lazy opening where supported. A generic picker should not fetch a historical record to list localities.

Carry a validated local return destination, including explicit navigation. Return to the full document after selection. Remove fragment routing constraints, controllers and JavaScript that have no remaining callers. Leave summary-specific selection behavior intact.

Verify switching localities, revisiting via browser history, and returning to filtered results. Check a single-locality site. A locality-scoped Building map must stay live. Check that two visitors sharing a Person or Census document see their own selections.

## 2 · Finish separating detail JSON and Forge requests

Inventory AgGrid callers here and move them in slice 4. Keep the HTML index in place throughout.

Inventory remaining .json, Accept-header and generated URL callers in Rails views, JavaScript, forms and tests. Record each consumer and destination in the child PR. Migrate callers with their endpoint. Remove unused detail serializers from controller paths and retire legacy Forge query dispatch once callers have moved. Keep serializers still used elsewhere.

Ordinary show serves HTML. Preserve grid JSON, autocomplete, Building update responses used by editors, Forge map/gallery/address data and Census filter metadata in the appropriate workflows. Keep unsupported formats from receiving cached HTML. Leave public API routes and response contracts intact.

Verify routing, negotiated formats, authorization, Forge dialogs and maps, grid requests and editor saves. Run public API request coverage. Check whether deployed old JavaScript needs a short transition before deleting a route. Avoid permanent compatibility code without an identified caller.

## 3 · Separate page choice from cache delivery

Start with People. Trace one hit, miss and bypass before extracting shared code. Decide the document from visitor and request facts. All three shared public documents omit flash messages regardless of cache availability. Keep notices on the grid, home and sign-in pages. Preserve intended flash, session, CSRF, metadata and locality behavior when caching is off or fails.

Keep one explicit Rails delivery path for capture, access checks, read, render, successful write and reporting. Reuse DetailPages::Cache and the existing resource cache classes. Keep HTTP concerns out of storage. Avoid a new hierarchy of controller callbacks. Use the normal request publication settings for access and include their fingerprint in cache reads and writes.

Negotiate detail formats in the shared delivery path. For unsupported formats, return an empty 406 before loading the record or reporting a cache status. Preserve HTML when the Accept header also offers an unsupported format.

Preserve generation capture before loading data, current publication and record checks on hits, and the inexpensive Census review probe. Respect filtered Building evidence, locality maps, nearby links for readers without JavaScript, and Census indexing headers. Keep signed-in responses private. Keep warm HEAD reads and cold HEAD non-population. Remove cache bookkeeping from unrelated endpoints where safe.

Verify cache enabled and disabled, cold and warm requests, two visitors, linked evidence edits, withdrawn review, disabled schedule, anonymous flash and failed population. Confirm a hit skips expensive page construction. Compare the existing Census benchmark on the same fixture before and after using a disposable test database. Update docs/census-detail-action-cache.md.

## 4 · Keep the RESTful index and extract the AgGrid backend

Work one resource at a time. Split the following steps into child PRs when useful.

1. Keep HTML `index` and Census HTML `search` in `MainController`, including restoration, page configuration and existing bookmark behavior. Extract shared search construction into services. Preserve the People and Buildings search keys derived from `MainController.name` and Census schedule-specific keys across all callers.
2. Route AgGrid row requests, column updates and applicable refinement and value lookups to `GridController`. Update endpoint URLs in the page configuration and JavaScript together. Check actual callers before assigning shared Census metadata to a frontend. Keep the existing grid translators. Make column redirects point explicitly to the HTML list. Bound row requests for People, Buildings, and Census, including requests without a pagination range.
3. Move `previous`, `next` and `return_to_search` into `NavigationController`. Separate directional actions, index restoration and column updates currently coupled through `SearchResultNavigation` and `AdvancedRestoreSearch`. Retain `SearchNavigationNeighbors`. Preserve the existing public paths and helpers.
4. Route the list CSV challenge and verified download to `ExportsController`. Preserve GET and POST behavior, retry URLs, permission checks and the full authorized result set. Keep summary exports in their existing workflow.

Verify HTML index routing and restoration with pre-existing searches and columns. Load multiple blocks of filtered, sorted rows. Confirm row requests leave saved preferences intact and a column change survives a reload. Compare grid order with Next and the full CSV across a block boundary. Exercise direct grid requests with restricted access, Census legacy redirects and schedule visibility, plus the navigation workflows from slice 0.

### Remaining controller work

People is complete through #800. Buildings grid, navigation and CSV merged in #801–803. The three Buildings cleanup steps below merged in #804–806. Continue with Census in the order shown.

| Order | Scope | What to verify before handoff |
| --- | --- | --- |
| 1 | Buildings lookups and photos | Restrict address suggestions to readable buildings before applying the five-result limit. Preserve history editing, media selection and photo redirects. |
| 2 | Buildings review | Keep Review on the detail page and in bulk actions. Saving edits leaves an unreviewed building unpublished. |
| 3 | Buildings form submission | Move history input handling into a service and finish simplifying Main. |
| 4 | Census grid | Preserve HTML landing and search, legacy redirects and schedule keys. Trace row, refinement, recorded-value and metadata consumers. Test schedule access, locality, summary filters, and independent preferences across schedules. |
| 5 | Census navigation | Apply the navigation contract with schedule access and canonical jurisdiction/year paths. Test summary results, sheet order, edit and failed save, and bare return to the correct schedule. |
| 6 | Census CSV | Verify both existing list entry points, POST and retry destinations, schedule access, full order and field formatting. Leave summary exports alone. |
| 7 | CensusRoute cleanup | After navigation and CSV, open a separate PR for [schedule resolution and search criteria](#censusroute-cleanup-handoff). Preserve schedule identity across controllers, views and redirects. |

For each grid, use the HTML page’s actual row URL. Test missing and oversized ranges, old saved columns, a column update and reload, and unchanged preferences after scrolling. With 103 matching rows and one excluded row, compare the two blocks, Next from row 100 to 101, and the verified CSV. Use a normal unrestricted search for this check.

After step 7, start slice 5 with Census review. Finish the four Census PRs and the separate [post-Census cleanup](#post-census-cleanup) before the final integrated review. Slice 6 is already complete.

### CensusRoute cleanup handoff

Give schedule resolution and search rules separate owners. Make this a dedicated PR after Census navigation and CSV, before extracting review. Keep the existing controllers and their authorization checks.

1. Replace `CensusRoute` with a small `HasCensusDefinition` concern shared by Census and Forge. Resolve and memoize the schedule through `CensusRegistry` using only the jurisdiction and year captured in the URL path. Unknown schedules must still return 404.
2. Use `CensusDefinition#year`, `#model` and `#route_options` directly where practical. Keep only the delegates and view helpers callers need. Remove duplicate definitions in summaries and bulk updates.
3. Add `CensusDefinition#search_key` using the existing `year_in_words || id` rule. Make the grid, HTML search restoration and bare navigation use that key explicitly. Check that the default in `RecordNavigationContext` cannot override it through concern inclusion order.
4. Move grid parameter definitions and navigation filters to `CensusRecords::SearchCriteria`. Keep range parameters out of navigation and CSV. The final Main cleanup below retires the temporary `filtered_landing?` redirect rule.

Verify two jurisdictions sharing a year retain independent searches and columns. Exercise bare Previous, Next and Return, explicit URL criteria, filtered and reset redirects, schedule access and unknown paths. Check HTML and JSON routing, CSV, Forge record links, summaries and bulk update views.

### Buildings cleanup handoff

1. Move the media address lookup, predecessor options and photo delivery out of Main. Keep the existing URLs and helpers. Exercise guest, signed-in, owner and privileged lookup visibility, multiple matching addresses, the actual media picker, predecessor permissions and the responsive photo variants used by the site and Forge.
2. Route the existing PUT review and POST bulk review to `Buildings::ReviewsController#create` and `#bulk_create`. Preserve per-record and bulk permissions, matching criteria, explicit ranges, CSRF and redirects. Verify success and failure messages refer to buildings and reflect actual outcomes.
3. New and edit forms save normally and return to the detail page without publishing the building. Review from the detail page after checking the building’s position on the map, or use the existing bulk review workflow. Keep the investigation field and preserve submitted values and rollback on failed validation, invalid relationships and stale history revisions.
4. Move split, combination, destination and revision parsing and related-record checks out of Main. Preserve strong parameters, history locking, form errors, and the MiniForge JSON update response. Keep the seven REST actions in Main. Exercise the history editor and failed submissions alongside the cache, grid, navigation, CSV and Forge regression suites. Do not change cache versions here.

### People cleanup handoff (completed in #800)

Use People as the reference for the next two resources. Keep `index`, `show`, `new`, `create`, `edit`, `update` and `destroy` in `People::MainController`. Keep authorization, form setup, strong parameters, validation errors, detail delivery and saved preferences working. Leave Buildings, Census and cache versions alone.

1. **HTML index.** Replace the single-format responder with an early HTML negotiation check before building the search. Preserve an empty 406 for unsupported formats and accept HTML when offered alongside an unsupported type. Use Rails implicit rendering for ordinary HTML. Keep `People::MainController.name` as the preference key, including for signed-in users. Preserve the CSV paths and negotiation from #799.
2. **Grid filters.** Move the implicit `advanced_search_filters.json.jbuilder` endpoint and its template to `People::GridController`. Keep the existing URL, route helper and JSON contract. Check Person read access. Fetching metadata must leave the saved search and columns alone.
3. **Media person lookup.** Move `/people/autocomplete` to a dedicated People autocomplete controller. Preserve the helper and extensionless URL, read access, fuzzy matching, ten-result limit, preloaded names and response fields. Use the route helper in the media form. The home page uses a different search endpoint. Leave it and the public API unchanged.
4. **Remove dead code.** Trace concern dependencies, implicit template actions and view helpers. Remove unused includes and redundant helpers where safe. Keep the detail navigation helper and the form and grid helpers still in use. Avoid adding a new controller hierarchy.

**Acceptance checks.** Verify route ownership and the URLs generated by the actual page. Test the grid filter controls and saved columns, mixed Accept headers, CSV challenge and retry, and the media form’s lookup and selection of a person with an alternate name. Test denied reads and the empty lookup result. Exercise new/edit forms and invalid submissions. Run affected request, routing, browser and JavaScript tests, then the full local checks. Report exact results and any gaps. Stop for David’s merge before Buildings.

### Navigation reference · completed for People in #798

**Scope for #798.** Move only the three member GET actions to `People::NavigationController`. Keep the existing helper names, URLs and `format: false` in `config/routes.rb`. Check route recognition in both directions. Keep HTML, CSV, editing and detail delivery where they are. Leave the grid row and column endpoints from #797 intact.

**Separate the responsibilities.**

- Trace `SearchResultNavigation` → `AdvancedRestoreSearch` → `RecordNavigationContext` before editing. Navigation should not install the HTML index restoration callback or a columns action. Keep restoration on the list. Preserve the existing Buildings and Census routes and behavior while they still share these modules.
- Keep `detail_navigation_params` available to the show template without putting the three actions back on Main. Shared documents have bare links. The existing browser code forwards explicit URL criteria. Opening a detail should run no neighbor query or navigation request.
- Use `People::MainController.name` for both the anonymous session and signed-in search lookup. Use the existing `ExtractNavigationParams`, `PersonSearch.generate` with the current user and creator scope, and `SearchNavigationNeighbors`. Keep columns and block ranges out of navigation. Do not duplicate the ordering query.
- Authorize the current Person before resolving destinations. Preserve bot rejection, no-store and noindex/nofollow. Build destinations with `person_path` and `people_path`. A controller-relative index redirect now points at the wrong controller.

**Acceptance checks.** Test the actual links and redirect locations.

1. From a sorted Smith grid open a Person, change the saved search in another tab, and follow Next, Previous and Return. The original criteria win, including explicit unfiltered `results=1`. Return flattens the criteria onto the grid URL. Check browser back and forward.
2. For a bare link check guest and signed-in remembered searches, sort alone, then default order without a remembered search. Bare Return goes to the HTML list without forcing `results=1`, so normal restoration runs. Preserve locality and saved columns.
3. Check wraparound, one result, hidden records and denied access. A bare Mary Jones link outside a remembered Smith search redirects with 303 to the Smith grid and shows the #796 notice there. Successful navigation has no notice. Leave flashes elsewhere alone.
4. Verify bot requests get 404 before neighbor lookup. Check headers and that each redirect preserves the correct context. Exercise the three record families when changing shared concerns.

Run the request specs for grid navigation, People search, search persistence, locality exports and anonymous detail caches, plus the anonymous People browser spec. Run the slice 0 checks for shared navigation changes and the full local checks before handoff. Report actual results and any skipped workflows.

## 5 · Extract secondary workflows selectively

After the Census review extraction, complete the four PRs below in order. David has authorized stacked drafts for this sequence. Base each draft on the preceding child if it is still open, otherwise use the updated #789 branch. Report each draft, commit and focused test results for review as you go. David merges.

For each move, follow the actual form or link through to its destination. Check authorization, permitted parameters, CSRF protection, redirects and failures. Run affected request and browser specs locally. Reserve the full local suite for the final integrated review.

### Census review handoff

Move the existing PUT `reviewed` and POST `bulk_review` routes to `CensusRecords::ReviewsController#create` and `#bulk_create`. Keep ordinary Save separate from Review. Preserve schedule access, review permissions, search scope, the existing bulk limit, redirects and model callbacks.

Both actions currently announce success even when validation prevents publication. `review!` can return the record after a failed save. Check the resulting review state before reporting success.

- For a single failure, show the validation errors and leave the record unpublished. Exercise the browser workflow from Edit through Save to Review on the detail page.
- For bulk review, report actual counts of newly reviewed, already reviewed and failed records. Keep successful reviews when another row fails.
- Add request regressions for a real validation failure and a mixed batch. Follow redirects and check the rendered messages against reloaded review timestamps and reviewer IDs. Verify that a repeat review preserves the original attribution and that out-of-scope rows stay untouched.

### Four Census PRs after review

1. **Person generation.** Move `make_person` and `bulk_person_match` to `CensusRecords::PeopleController#create` and `#bulk_create`. Both create people from transcriptions using `People::GenerateFromCensusRecord`. Keep linking an existing person distinct. Exercise the detail button and the grid’s Manage records menu. Preserve their respective permissions, schedule, filters, first 100 rows and return destinations. Verify bulk generation skips linked rows and reports actual creations.
2. **Transcription autocomplete.** Move `autocomplete` and `building_autocomplete` to `CensusRecords::AutocompleteController`. Keep the existing suggestion services and response shapes. Exercise attribute suggestions in transcription and bulk update forms, plus building selection by address and locality. Check empty results and denied schedule access. Grid refinements and recorded values stay in Grid.
3. **Retire Census multisearch.** Remove Census search-document maintenance and the administrative rebuild endpoint, menu item and Rake task. Census name lookup uses its own name columns and trigram indexes. Leave the existing search-document table and rows in place. This decision supersedes the earlier Admin controller extraction.
4. **Finish Main.** Aim for the seven REST actions. Route both HTML entry points to `index` and follow the URL rules below. Replace `save_as` with the Add another workflow below. Keep ordinary form preparation, validation and rendering together. Consider a form submission service or grid view model only if the remaining logic warrants one.

### Census list URLs in the final cleanup

- Remove `filtered_landing?`, its query key list and the HTML and CSV callbacks that permanently redirect filtered requests. Serve a filtered year URL directly. Keep generating `/search` links and keep the existing crawl rules. Preserve the jurisdiction redirects for legacy paths and carry the original query through unchanged.
- Set `X-Robots-Tag: noindex` on filtered HTML using the search already built for the page. Cover active filters, summary selections, scope, explicit sorting and locality. Keep bare year and individual record indexing unchanged and respect stricter site settings. Leave CSV verification and its robots headers intact.
- Verify both URL forms return the same grid criteria. Exercise a sorted landing page saved with `results=1`, a remembered search, reset, invalid filters, legacy bookmarks and verified CSV. Update the crawl policy description in `docs/configuration.md`.

### Add another person during transcription

The transcriber should type shared information once. When they save a person and choose “In this family”, the next form should already contain the family number, address and surname and point to the next line on the census sheet.

- **From new or edit**, a successful Save with a continuation choice goes directly to the next prefilled new form. Use the values just saved, including corrections. Skip the detail page and avoid a second prompt. A failed save keeps the current form, entered values, choice and errors. Preserve ordinary Save and the existing return to a linked Person.
- **From detail**, let Add another open `new` by GET with the source record ID and continuation choice. Resolve the source within the URL’s schedule, check read and create permissions, and leave the database unchanged until Save.
- Share the five choices across both entry points. Use `NextCensusRecordAttributes` to carry the appropriate fields for the same family, dwelling, street, page or enumeration district and advance the line, side and page. Keep the prefill allowlist. Never copy the previous record’s Person link or review status.
- Browser-test consecutive entries and starting from detail. Check corrected values, validation failure and retry, and a fresh unsaved form. Cover each choice, end-of-side and end-of-page transitions, and denied source access with focused specs.

### Post-Census cleanup

After reporting the final Census Main PR, open one separate draft for the following cleanup. Stack it on that PR if still open, otherwise branch from updated #789. Leave cache versions unchanged.

- **Crawler detection.** Confirm Forge and Media have no remaining callers of `bot?`, then remove their unused `BotDetection` includes. Drop redundant lowercasing and individual patterns already covered by the case-insensitive `bot` and `spider` matches. Preserve the other recognized agents. Verify ordinary browsers still navigate and recognized crawlers receive the existing 404 and headers before record or neighbor lookup on Previous, Next and Return across all three resources.
- **Utility links.** Remove `rel="nofollow"` only from the administrator-only vocabulary terms CSV and Census coverage template links. Check the rendered links and access restrictions. Preserve public link attributes, media and narrative permissions, and the existing crawl rules.
- **Nearby Buildings.** Move `SearchQueryBuilder#navigation_neighbors` into a private `BuildingSearch` method for the five nearest buildings. Its only caller always deduplicates, so remove the `unique` option. Preserve distance order and apply the five-row limit before deduplication. Test a duplicate within the five, wraparound and a record outside the selection. Keep ordinary Buildings, People and Census navigation on `SearchNavigationNeighbors`.

Run focused navigation, admin, Forge and media checks. Report the draft, head and results, then stop for the integrated review.

## 6 · Report invalidation failures after commit

David pulled this decision forward into the Buildings increment of slice 3, before the Census delivery migration. Cache read and population failures serve live HTML. Failed invalidation logs the affected cache and the cause. The edit remains committed, and readable HTML may remain stale until a generation changes or the entry expires. The shared settings snapshot still governs publication before cache hits. Record access checks run on live renders.

Remove persistent suspension and leave old marker rows inert. Follow the [expiry and recovery steps](census-detail-action-cache.md#rollout-purging-and-recovery) when invalidation fails.

## Final review of #789

- Review the combined diff against master. Confirm no unfinished child PR is required for the branch to work.
- Run bin/check, the project JavaScript tests and Brakeman on the integrated head. Report actual results, omissions and benchmark comparison. Compare the three HTML cache versions with master. Each final version on #789 should be exactly one higher than its counterpart on master. Do this once before release.
- Walk through anonymous and signed-in searches across all three resources, explicit and bare links, two tabs, browser history, locality changes, Forge dialogs, an edit and a review withdrawal. Check the public API and canonical HTML routes.
- Summarize remaining tradeoffs for David. He decides whether to merge #789 into master.
