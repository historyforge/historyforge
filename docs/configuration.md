# Site configuration

Use this with [first installation](installation.md) and [ongoing operation](operating.md).

There are two places to configure a site:

- **In the browser, under Admin → Settings:** change your organization's details,
  contact and sender addresses, map center, and which census years visitors can see.
- **On the server, through Dokku:** configure the database connection, outgoing
  email service, domain, and application secrets. These are called environment
  variables because Dokku supplies them to the application when it starts.

Most day-to-day collection changes belong in the browser. Do not edit source
code or build an image to change your community's settings. Initial defaults
include Tompkins/Ithaca details; review and replace them for your community,
including county, city, state, sponsor, contact address, and map center.

The sender address identifies outgoing mail; the SMTP settings connect to the
service that delivers it. Configure both. The contact address is where messages
from your site's contact form should arrive.

The basic installation guide configures the local database connection for you.
For a separate database service, follow [managed PostgreSQL](managed-postgresql.md).

## Configure a new collection

Use Admin → Settings for sponsor name/URL, contact email, mail sender, map center,
census visibility, and building-entry permissions. Create localities separately.
Census years start hidden on a new hosted site. Enable the years you want
people to work on, and choose when to make them visible to public visitors.
An empty search page may mean the year is hidden or has no published records.

The default street map uses OpenFreeMap; displaying it does not require a Google
Maps account. Converting addresses into map coordinates is a separate operation,
called geocoding, which uses a configured Google geocoding key. Set up the
integrations you intend to use and verify them with your own records.

Facebook authentication is optional; configure its enabled
setting and startup credentials together if used. External service account setup
and pricing belong in those providers' current documentation.

For historical layers, see [Publish a map or mosaic from HFMaps](historical-overlays.md).

## Protect searches, downloads and forms with reCAPTCHA

We recommend setting up **reCAPTCHA v3 before opening a site to the public**.
Besides helping prevent spam on contact, registration and volunteer forms,
it helps limit automated requests that run expensive Census queries, generate
summaries or export entire result sets as CSV.

Register your site's hostname for reCAPTCHA v3 and enter both
`recaptcha_site_key` and `recaptcha_secret_key` under **Admin → Settings → API Keys**.
If either key is missing or blank, visitors can use public Census searches,
summaries and CSV downloads without a human check. Existing permissions and
Census publication settings still apply.

With both keys configured, anonymous visitors complete one check at
`/human-check` for Census searches, Census summaries and all CSV downloads.
The check requires JavaScript and cookies. A successful result (action
`human_check`, minimum score 0.5) returns visitors to their original URL
and lasts up to 24 hours in that browser session. If verification fails,
visitors can retry or sign in. Signed-in users skip the check. Individual
public records and People and Buildings searches remain open.

An unverified GET returns a small, uncached HTML page. Its script opens
`/human-check` with the original destination. Clients that only follow HTTP
redirects stop at that first response. The verification page submits its
CSRF-protected form and replaces itself in browser history with the local
URL validated by Rails. CSV requests return to the download page, which
submits the separate download POST. An expired pass on a download POST
triggers a 303 redirect to verification so the browser can restart from GET.

## Server settings

Set these with `dokku config:set --no-restart APP KEY=value` before deploying, or
restart the app after changing them on an existing installation. Replace `APP`
with your Dokku app name. For example, on the server:

```sh
dokku config:set community-hf APP_NAME='Our Community HistoryForge'
```

For an existing site, omitting `--no-restart` makes the change take effect by
restarting the application. The installation guide uses `--no-restart` because
the app has not been deployed yet. Keep passwords and application secrets private.

| Variable | Purpose |
| --- | --- |
| `DISALLOW_INDEXING` | Set exactly `true` to ask search engines to exclude this installation using `X-Robots-Tag: noindex, nofollow`. Unset or other values leave indexing behavior unchanged. |
| `DATABASE_URL` | Database connection: supplied by the local Dokku Postgres link, or set explicitly for a managed cluster. |
| `SECRET_KEY_BASE` | Rails signing/encryption secret; generate locally and retain between releases. |
| `DEVISE_SECRET_KEY` | Devise authentication token secret; retain between releases. |
| `RAILS_ENV`, `RACK_ENV` | `production` for deployed sites. |
| `APP_NAME` | Site identity. |
| `CENSUS_DATA_LICENSE_URL` | Optional HTTP(S) URL for the installation's census transcription license. Published in the public census API and JSON-LD. |
| `BASE_URL` | Canonical hostname, such as `history.example.org`, used by Person URLs, sitemaps, mail, and authentication defaults. |
| `WEBAUTHN_ORIGIN` | Exact HTTPS origin for passkeys, such as `https://history.example.org`. |
| `WEBAUTHN_RP_ID` | Passkey relying-party hostname, such as `history.example.org`. |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD` | Outgoing mail service connection. |
| `RAILS_MAX_THREADS` | Puma threads and the container database connection pool; tune together with memory and workload. |
| `FACEBOOK_LOGIN_APP_ID`, `FACEBOOK_LOGIN_SECRET` | Optional OAuth credentials read during initialization. |
| `AIRBRAKE_ID`, `AIRBRAKE_KEY`, `AIRBRAKE_URL` | Optional error reporting. Custom notice servers use local settings. Only the default Airbrake API uses hosted configuration polling. |
| `GA4_MEASUREMENT_ID` | Optional Google Analytics 4 measurement ID (`G-…`). A valid ID loads the Google tag directly and takes precedence over `GOOGLE_ANALYTICS`. |
| `GOOGLE_ANALYTICS` | Optional legacy tag or container ID. Used when no valid `GA4_MEASUREMENT_ID` is configured. |

Choose a stable domain: changing it later can affect saved passkeys (the login
credentials stored on users' devices). SMTP being unset does not disable mail.
Test delivery to an address you control before inviting community members.

## People publication

People is publicly readable across the finder, profiles, grid, exports, Forge,
and public API. Person URLs are eligible for the sitemap under the site's
indexing policy. Sites that previously disabled People should plan for API
and sitemap exposure when upgrading. The settings menu hides the former
**Enabled Public** and **Enabled Private** switches. The application ignores
their values but keeps them in the database so a code rollback restores each
site's prior choices. No data migration is needed. Linked Census records and
media still have their own access rules.

## Search engine visibility

For a public community collection, leave `DISALLOW_INDEXING` unset. Search
engines can discover its person, building, and census record pages.
A development site running only on your computer at `localhost` is not publicly
reachable and does not need this setting.

The Forge itself is an interactive JavaScript map. Its map view offers little
standalone content for a search result; the individual record pages are more
useful destinations. The bundled `robots.txt` excludes Forge views, filtered
census searches under `/census/search/`, and summaries under `/census/summary/`.
Bare year pages and individual census records remain crawlable. Filtered year
and search URLs render directly with `X-Robots-Tag: noindex`. Legacy Census URLs
preserve their original query strings when redirecting to the corresponding
jurisdiction-aware URL. List CSV forms and downloads use
`X-Robots-Tag: noindex, nofollow`.

### Public sitemaps

Submit `https://your-host.example/sitemap.xml` on the canonical host to search
engines. The index links to root-level files such as `/sitemap-people-0.xml`
and `/sitemap-buildings-0.xml`.
An installation that serves its own `robots.txt` at the proxy can advertise the
absolute index URL with a `Sitemap:` directive. Copy the bundled crawl rules to
the proxy file to apply the same policy.

The application generates the index and each file on demand. Each file covers
a fixed range of up to 50,000 IDs for one resource type. The index skips empty
ranges. All Person records are eligible. Building files list reviewed Buildings. Each URL uses the same
canonical origin as its public page. Set `BASE_URL` to pin the origin across
hostname aliases. A bare hostname uses HTTPS, an explicit scheme and port are
preserved, and an unset value uses the request origin.

The index and each file cache their rendered XML and ETag independently for
24 hours. Keys distinguish the installation database and canonical origin,
and separate resource types and shard numbers. The index varies with public
Census access, and Person shards vary with the publicly visible census years.
Routine record changes appear when the affected entries refresh. The first
request after expiry regenerates an entry. For a recently expired entry,
Rails FileStore can serve the previous representation to overlapping requests
for up to 10 seconds while regeneration runs. Cold misses and entries expired
for longer than the race window can still regenerate concurrently.

Successful responses use `Cache-Control: public, no-cache`. Crawlers can
store the XML and reuse it after a matching `If-None-Match` returns an empty
HTTP 304. Revalidation honors the site indexing policy. Setting
`DISALLOW_INDEXING=true` disables the whole sitemap. Empty indexes and shard ranges also return HTTP 404.

Each Person entry's `lastmod` uses the latest available Person update or public
reviewed census update or review time. It never uses sitemap generation time.
Changes to associated media, narratives, and other household records are not
independently tracked by this timestamp. Building entries omit `lastmod`.

See [sitemap performance](sitemap-performance.md) for cold query costs, cache
storage, and the shard-size comparison.

If you have a publicly reachable installation that you want excluded from search
results, set this on that app, replacing `community-hf` with its Dokku app name:

```sh
dokku config:set community-hf DISALLOW_INDEXING=true
```

This restarts the app and adds an HTTP `X-Robots-Tag: noindex, nofollow` header.
During initial installation, add `--no-restart` and the setting will take effect
on the first deployment. It applies to this installation, not every site using
the shared image. To return to normal indexing behavior:

```sh
dokku config:unset community-hf DISALLOW_INDEXING
```

This is a request to search engines, not privacy or access control. People can
still visit the site. Search engines must be able to crawl a page to read the
header, so it cannot guarantee removal of map URLs already excluded by
`robots.txt`. See [Google's indexing instructions](https://developers.google.com/search/docs/crawling-indexing/robots-meta-tag).
The header covers responses served through the application; content served
separately by a proxy or external storage needs its own configuration.

## For contributors: settings in application code

Consult [mailer initialization](../config/initializers/historyforge_mailer.rb) and
[passkey configuration](../config/initializers/devise_passkeys.rb) when changing a
site's domain or mail provider. Changing the passkey relying-party domain affects
existing credentials; use a stable domain. SMTP being unset does not disable
production mail. For release testing, use the email precautions in
[testing a release on a separate site](deployment.md#test-a-release-on-a-separate-site).

`SECRET_KEY_BASE_DUMMY` is used only by isolated build/smoke commands, not real
sites. The image contains its own database configuration: do not copy
a developer's `config/database.yml` into a deployment.

The current API is `AppConfig[:mail_from]`, not `AppConfig.mail_from`.
[AppConfig](../app/models/app_config.rb) loads database settings and falls back to
an uppercase environment key. The implementation uses Ruby `||`: a database
`false` also falls through to the environment. Treat this as existing behavior,
not a reliable way to override a boolean with an environment string.

[Setting.add](../app/models/setting.rb) creates missing settings; it does not
replace an existing setting's value or metadata. Changing a seed default or its
source environment variable will not overwrite an administrator's existing value.
Edit the setting in the UI or write an explicit migration when that is intended.
Avoid AppConfig in initialization that must work before a database is available;
it calls `Setting.load` first. The mailer correctly reads its boot configuration
directly from ENV.

Add a new setting in [db/seeds.rb](../db/seeds.rb), for example:

```ruby
Setting.add 'be_happy', type: :boolean, value: '1', group: 'Faces',
            name: 'Show a happy face', hint: 'Display a happy face on census pages.'
```

Read it as `AppConfig[:be_happy]`. Supported types are `boolean` (`'1'` is true),
`integer`, `number`, and string. Update example configuration when introducing a
startup environment variable; include the app name in every Dokku config command.
