# Building and deploying HistoryForge

For a new site, start with [first installation](installation.md). This guide covers
the contributor and maintainer workflow: building images, publishing releases,
and deploying to one or several already-provisioned installations. If you run
the published package for your community, use [updating your site](operating.md);
that path needs no repository checkout.

The root Dockerfile builds this checkout, including production assets. It does
not download the maintainer's application image. Docker with Buildx is required.

## Choose an image repository

You can run one or several sites using `dfurber/historyforge:latest`, as described
in the [installation guide](installation.md). If you want to distribute your own
version across your sites, publish images under an account you control.

For Docker Hub, create an account and an image repository named `historyforge`.
If your account name is `yourname`, the image repository will be
`yourname/historyforge`. Docker Hub hosts the **registry**; the **repository**
holds the versions of your application within it. There is no separate registry
server for you to install or maintain. In the examples below, replace
`your-registry/historyforge` with your actual repository name.

On the computer where you will build and publish releases, authenticate with:

```sh
docker login
```

Owning the repository lets you distribute shared code changes and retain the
releases your sites depend on. You also take responsibility for testing updates
and maintaining those images. Keep known working releases available for recovery.
If you choose a private repository, each deployment host also needs credentials
to download from it.

You do not need a separate image repository for every site. Build and test one
release, publish it once, and deploy its exact identifier (the **digest**) first
to a canary and then to the other sites. Each site's configuration, database,
secrets, and uploaded files stay outside the image and remain separate. The
following sections explain how to build, publish, and roll out those releases.

## Build your own application

```sh
bin/image-build historyforge:local
bin/image-smoke historyforge:local
```

The default target is linux/amd64, matching the existing production hosts. Set
`PLATFORM=linux/arm64` when building for an ARM server. The smoke check validates compiled assets and the runtime user, starts a disposable
PostgreSQL 17 container, loads the schema, boots the actual runtime image, and
requests `/check.txt`. It removes the temporary containers, database volume, and
network afterward. This verifies startup with a fresh schema, not all application
workflows or migrations against existing production data.

On Apple Silicon Macs targeting `linux/amd64`, the build precompiles production
assets on the host when Ruby, Bundler, Node, Yarn, and rsync are available.
Docker copies in the resulting assets and skips its JavaScript dependency and
asset build stages. Other hosts and targets compile assets in Docker by default.
Set `PRECOMPILE_ASSETS=host` to force host precompilation with a configured local
toolchain, or `PRECOMPILE_ASSETS=docker` to force compilation in Docker. These
overrides also work with `bin/image-publish` and `bin/deploy --publish`.

The deployment script has isolated failure-path checks: run
`bin/deploy-test` without contacting any servers. It requires Python 3 and Ruby,
but no additional Python packages, Docker, or running Rails application.

Supply `DATABASE_URL` and `SECRET_KEY_BASE` at runtime. Persist `/app/storage`
and any legacy upload/map directories your installation uses. The application
runs as UID/GID 32767, preserving the existing fleet's ownership convention.
Prepare mounted-directory permissions accordingly. The container listens on
port 5000 and expects an HTTPS-terminating proxy for normal application traffic.
For a new installation, follow the [schema bootstrap and initialization sequence](installation.md#5-bootstrap-the-empty-database-from-the-selected-image)
before the first Dokku deployment. Do not use schema loading to upgrade an existing database. Never use the smoke test's
dummy secret for a real installation.

The locality picker and CMS action lookup caches use `/app/storage/site-lookups`
in production. Give every instance of a site access to the same writable storage
volume. If instances run on different hosts, mount a shared filesystem with file
locking and atomic rename support, and set `HF_SITE_LOOKUP_CACHE_DIR` on each
instance if that directory differs from the default. Keep the cache directory
separate for each site. Its files are rebuilt from the database as needed.
The shared settings cache lives in its owner-only `restricted` subdirectory
because settings can contain credentials. All instances of a site must use
the same application UID to share those entries.

## Anonymous Census action cache pilot

Set `HF_CENSUS_ACTION_CACHE=1` on a pilot installation. Rails FileStore writes
compressed cache entries under `/app/storage/cache/census-details` by default.
Workers can share the same site volume. Keep this directory separate for each
installation and use `HF_CENSUS_ACTION_CACHE_DIR` to override its location.
The cache version includes the revision built into the image. Standalone
deployments can set `HF_RELEASE_REVISION` to a unique value for each release
to share entries across processes. Remove the flag and restart the app to
turn off the pilot.

Rails checks public access and the current record and household on every
request before reusing a document. Edits, household moves, review changes, and
changes to public access take effect on the next request after commit, including
bulk database updates. A hit skips the full Rails view rendering. Pilot
responses show `X-HistoryForge-Census-Cache: HIT` or `MISS` and have
`Cache-Control: no-store` so browsers and proxies go back to Rails for updates.
There is one file per cached record, with a ten-minute expiry. Run
`bin/rails runner 'CensusRecords::DetailPageCache.store.cleanup'` periodically if
you want expired files removed from disk before those records are visited again.

Signed-in requests, JSON, Forge embeds, CMS overrides, and Turbo Frames remain
dynamic. Requests with query parameters other than `navigation` also bypass the
cache. Keep the existing Nginx routing and rate limits for the pilot.

## Detail-page rate limits on Dokku

`bin/deploy` applies the checkout's Nginx policy to each selected installation
after the app deploy and before the public health check. It sends two managed
includes over the existing SSH connection and keeps Dokku's stock vhost.
The remote step needs Python 3.8 or later and root privileges, either through
the SSH account or noninteractive sudo. You can run `bin/deploy` with the
current image digest to apply a policy change without publishing a new image.
A direct `dokku git:from-image` deployment leaves the host's current policy in place.

The policy allows 120 requests per minute per client IP, with a burst of 20
shared between Census record and People detail pages. It applies to HTTPS GET
and HEAD requests. Canonical Census summary GETs and HEADs have a separate
per-IP budget of 30 requests per minute with a burst of 12. This covers
extensionless and `.html` URLs, including query variants. Explicit `.csv`
URLs and POSTs stay outside this limit. Both limits use the hostname from
the deployment inventory. Apps on the
same host have independent budgets. If a CDN proxies the site, configure
Nginx to use the real client address from that trusted proxy.

The remote step validates the complete Nginx configuration before reloading,
restores the previous includes on failure, and skips the reload when those
files already match. The rollout reports policy failures as verification
failures. Existing search limits stay in place. On Tompkins the step replaces
the original detail rule and retains its rejection log.

Check rejections in `/var/log/nginx/historyforge-<app>-detail-limit.log` or
`/var/log/nginx/hf-detail-limit.log` on Tompkins. Each record contains the time,
client IP, route family, status, and user agent. Run `bin/detail-rate-limit-test`
locally with Nginx and OpenSSL to exercise the policy.

## Publish a release

Commit the release first. Authenticate to your chosen container registry.

```sh
bin/image-publish your-registry/historyforge
```

Publishing requires all intended changes to be committed, with no uncommitted
changes or untracked files. This ties the published code to its source commit.
It does not update the public `latest` tag. It looks up a tag consisting of the
full source commit and target platform (for example, `COMMIT-linux-amd64`).
If that image already exists in the registry, it returns its digest. Otherwise
it runs `bin/check`, builds and smoke-tests the image, then pushes that exact
image without rebuilding. Registry lookup failures other than a missing image
stop publishing. The final output line is its immutable registry digest.
Previously published commit/timestamp tags can still be deployed by their digest.
Treat the commit/platform tag as immutable: use a new commit to deliberately
build a new release. Keep successful release
images in the registry; do not prune them merely because a newer release exists.
No production credentials are needed to build or smoke-test an image.

## Configure and deploy a fleet

Copy `config/deploy.example.json` to ignored `config/deploy.json`. Set your image
repository and list installations in rollout order, each with a unique name,
SSH host alias, Dokku app, and public HTTPS URL. The SSH account must be able to
run `dokku` (these scripts expect a shell account, not Dokku's restricted SSH
command interface). Configure registry access on each host if the image is private.

```sh
bin/deploy your-registry/historyforge@sha256:REPLACE_WITH_64_HEX_DIGEST
# Select one installation for initial adoption or recovery:
bin/deploy your-registry/historyforge@sha256:REPLACE_WITH_64_HEX_DIGEST canary
```

For the combined test → build → smoke-test → publish → deploy workflow, use
`bin/deploy --publish [INSTALLATION ...]`. This requires a clean checkout. If
the current commit and target platform are already published, it skips the
application checks, asset compilation, image build, smoke test, and push, and
deploys the existing registry digest. If the image is missing, it runs the full
publishing workflow first. Both paths still perform the normal rollout and health
checks. Explicit digest deployment also skips publishing and is suitable for
recovery.

The first selected installation is the canary. After its Dokku deployment and
external health check pass, the remaining hosts deploy in parallel. Apps on the
same SSH host deploy in inventory order. A failure skips that host's remaining
apps while other hosts finish, and the command exits nonzero. The final summary
lists failed and skipped installations by name and host/app. For failures it
reports the failing step and includes recent SSH/Dokku or curl output when
available. There is no `--all` rebuild and no implicit use of `latest`.
`bin/deploy-push` is a compatibility alias for `bin/deploy`; the old
`lib/docker/build` command prints migration guidance.

Use `DEPLOY_CONFIG` to select another configuration. State is recorded atomically
in `tmp/deploy/releases.json`, keyed by host/app, with desired, successful and
previous successful digests. Back up this file or set `DEPLOY_STATE_DIR` to a
persistent operator-owned directory. All runs from the same state directory are
locked against overlap. Use one deployment coordinator: this local lock does not
coordinate independent machines or manual Dokku commands. Dokku's own deployment
locking still applies on the server.

A first deployment has no recorded previous release. Before migration, record and
retain each existing working image separately. An external verification failure
can occur after Dokku has switched traffic; the recorded successful release is
therefore the last *verified* release, not a guarantee of what is currently running.
Inspect the server before recovery. A rerun of an identical digest may be a Dokku
no-op; it is not a substitute for repairing missing local image state.

## Test a release on a separate site

Maintainers can use a separate server installation to check deployment and
application behavior before updating live collections. This is an optional
release-testing workflow, not a prerequisite for community installations or
local development. A site used this way is called a canary.

Provision it using the installation guide, with its own app, domain, database,
uploaded files, and secrets. Use a small test collection. Configure a mail capture
service—a test inbox that catches outgoing messages instead of delivering them
to the named recipients—and verify it before testing invitations or resets.
Do not copy live user accounts or credentials into the test installation.
For a publicly reachable test site, see [search engine visibility](configuration.md#search-engine-visibility).

Add the site to `config/deploy.json` with a name such as `canary`. From your
checkout, build, test, publish, and deploy to that entry alone:

```sh
bin/deploy --publish canary
```

Check the site in a browser and keep the published release identifier from the
command output. Deploy that same release to explicitly selected community sites
after review. The rollout script checks HTTP health but does not pause for your
manual review; selecting the canary alone gives you that time.

To keep a demo site stopped between deploys, add `"demo": true` to its
installation entry in `config/deploy.json`. This setting expects the Dokku
Let's Encrypt plugin. The deployment normally starts a new release. The
script also runs `ps:start` so a retry of an identical release can bring a
stopped demo back up. It runs `letsencrypt:auto-renew` for the demo app before
checking the public HTTPS URL, then attempts to stop the app even if a
deployment or verification step fails.

Use `--keep-demo-running` after the digest or `--publish` to leave a demo running
for a presentation or troubleshooting.

```sh
bin/deploy --publish --keep-demo-running demo
```

A failed shutdown makes the deploy command fail and blocks further rollout
if the demo is the canary. If HTTPS verification passed, the coordinator still
records the release as the last successful digest and reports `stop_failed`.

If the test installation shares a server or database cluster with live sites,
its resource use can affect them. Use separate infrastructure for load tests or
disruptive recovery experiments.

## Advanced: recovery and deployment validation

Redeploy an explicitly selected retained digest to the affected installation with
`bin/deploy`. Do not rebuild old source and assume it produces the same image.
If Dokku reports a missing app image or an identical-image deployment is skipped,
inspect the app repository/image state and use the appropriate Dokku rebuild or
recovery procedure. Image deployment still uses Dokku's lifecycle and is not a
proven fix for issue dokku/dokku#9034.

The existing app.json predeploy hook runs migrations and seeds. Keep migrations
compatible with both old and new application versions and seeds repeatable.
Image rollback does not roll back the database. Back up databases independently.

Before fleet adoption, use a nonproduction installation to verify Procfile and
app.json extraction, runtime configuration, port 5000, storage permissions,
migrations, successful deployment, a failed candidate, and recovery to a retained
release. Ensure the host has enough memory to run old and candidate processes at
once. Investigate startup logs and OOM evidence before changing health timeouts.

This change prepares the workflow; it does not change server configuration,
publish an image, or migrate any live installation automatically.

## Manual database exports

These commands are for operators who need a portable database copy, for example
before database maintenance or moving a site. Routine DigitalOcean backup setup
is covered in the installation guide. Run these on the Dokku server with the
app and database variables set as in that guide.

For **local PostgreSQL**, export on the Dokku host:

```sh
umask 077
dokku postgres:export "$HF_DB" > "$HF_APP-database.dump"
```

For a **managed cluster**, use its built-in backups for routine operation. Dokku's
`postgres:export` applies only to plugin-managed services, not your external
cluster. For a portable logical export, use a PostgreSQL client matching the
server major version (the application image's older `pg_dump` may not work):

```sh
HF_DB_CERT_DIR="/var/lib/dokku/data/storage/$HF_APP-db-cert"
export DATABASE_URL=$(dokku config:get "$HF_APP" DATABASE_URL)
umask 077
docker run --rm -v "$HF_DB_CERT_DIR:/app/db-cert:ro" \
  -e DATABASE_URL postgres:17-bookworm /bin/sh -ec 'pg_dump --dbname="$DATABASE_URL" --format=custom --no-owner --no-acl' \
  > "$HF_APP-database.dump"
unset DATABASE_URL
```

Use that client tag only with a PostgreSQL 17 server; match your selected major
version otherwise. Confirm the export command succeeds before keeping the dump.
Provider backups do not include files uploaded to the application server.


Database exports do not include uploaded files. For a complete manual copy,
include the site's upload directory and configuration separately. Test restores
in a separate database, not over a running collection.

## Upgrading invitation storage to Devise Invitable 3.x

Rehearse on a canary before upgrading other sites. Back up each installation
and pause invitation creation, acceptance, and resends, including background
delivery, until the migration and application switch are complete. Keep the
same application secrets so previously emailed links can still be verified.
After switching, confirm an outstanding 2.x link can be accepted, a new admin
and volunteer invitation can be sent and accepted, and ordinary login works.

The migration keeps the old invitation columns on `users`. The new application
writes invitation state to `devise_invitations`. If rolling back, pause writes
again and export both tables before switching. For each affected user, reconcile
the current invitation with the saved 2.x columns. Preserve accepted timestamps
and inviter attribution. For a still-pending invitation created or resent on 3.x,
clear any stale token on the user and send a fresh invitation after switching
back. Devise Invitable 2.x cannot read the links issued by 3.x. Keep user IDs and
volunteer application links intact, and retain the shared table for audit and
reconciliation. Test this process on a copy before applying it to a live site.
