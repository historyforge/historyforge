# Building and deploying HistoryForge

For a new site, start with [first installation](installation.md). This guide covers
the contributor and maintainer workflow: building images, publishing releases,
and deploying to one or several already-provisioned installations. If you run
the published package for your community, use [updating your site](operating.md);
that path needs no repository checkout.

Local image builds use Docker with Buildx to assemble this checkout and its
production assets. The fleet coordinator uses Ruby, Git, SSH, and curl.
It needs no local Docker installation.

See the [FireHOL web firewall runbook](firehol-web-firewall.md) for optional
host-level IPv4 reputation filtering.

## Choose an image repository

The [installation guide](installation.md) and [update guide](operating.md)
use `ghcr.io/historyforge/historyforge:latest`. Maintainers deploy by commit
or digest from the same repository. Public downloads need no registry login.

To distribute your own version, use a repository you control. Replace
`ghcr.io/yourname/historyforge` in the examples with your repository name.
On the computer where you build releases, [authenticate to GitHub Container
Registry](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry#authenticating-to-the-container-registry)
with permission to publish packages.

```sh
docker login ghcr.io --username yourname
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
overrides also work with `bin/image-publish`.

The deployment script has isolated failure-path checks: run
`bin/deploy-test` without a network connection. It requires Git, Python 3 and
Ruby 2.7 or newer. It uses no additional Python packages, Docker, or Rails.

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

## Anonymous detail-page caches

Production Rails uses FileStore at `/app/storage/rails-cache`. All web processes
and maintenance commands for an installation must use the same directory on
the mounted storage volume. Set `HF_RAILS_CACHE_DIR` to override the location.
Enable anonymous Census, People, and Building detail-page caching together with `HF_ACTION_CACHE=1`.
See [detail cache operation](census-detail-action-cache.md) for when to bump the
HTML versions and how to purge or clean up entries.

### Optional Solid Cache for a single Dokku host

Use a separate, persistent local directory per installation. SQLite WAL requires
all containers to run on the same host with local filesystem locking. Keep
FileStore for multi-host installations. Never put the database under the Rails
cache directory, where nightly cleanup walks every file.

For Tompkins, deploy the image first. Confirm that both run and deploy mount
`/var/lib/dokku/data/storage/storage` at `/app/storage`. On hfith run

```sh
dokku storage:report hf
sudo install -d -m 0700 -o 32767 -g 32767 /var/lib/dokku/data/storage/storage/detail-cache
dokku config:set hf HF_ACTION_CACHE=1 HF_SOLID_CACHE_DIR=/app/storage/detail-cache
```

The config change restarts the app. At boot Rails verifies the directory and WAL
mode and initializes the cache table under a filesystem lock. No PostgreSQL
migration, additional service or job worker is needed. A missing or unwritable
directory prevents startup. For rollback run `dokku config:unset hf HF_SOLID_CACHE_DIR`.
Both stores use the same PostgreSQL generation checks. Old FileStore entries
age out through the existing nightly task.

Request the same public detail URL twice without cookies and check
`X-HistoryForge-Detail-Cache` for a hit on the second request. Check the
database and WAL under `detail-cache` for activity and logs for
`SolidCacheStore` errors. Allow space for both stores during warmup.
Solid Cache uses write-triggered eviction with a 3 GiB estimated entry target
and a one-week age limit. Monitor actual disk usage separately. Indexes, free
pages and WAL can take the directory above the target. Exclude this disposable
directory from backups and never move it while containers are using it.

## Request rate limits on Dokku

`bin/deploy` applies the checkout's Nginx policy to each selected installation
after the app deploy and before the public health check. It sends two managed
includes over the existing SSH connection and keeps Dokku's stock vhost.
The remote step needs Python 3.8 or later and root privileges, either through
the SSH account or noninteractive sudo. You can run `bin/deploy` with the
current image digest to apply a policy change without publishing a new image.
A direct `dokku git:from-image` deployment leaves the host's current policy in place.

The policy allows 120 requests per minute per client IP, with a burst of 20
shared between Census record and People detail pages. It applies to HTTPS GET
and HEAD requests. Building detail pages and canonical Census summaries each
have their own independent per-IP limit of 30 requests per minute with a
burst of 12. Both limits cover HTTPS GET and HEAD requests for extensionless
and `.html` URLs, including query variants. Building navigation and editing
routes stay outside the Building limit. Explicit `.csv` URLs and POSTs stay
outside the summary limit. HTTPS POSTs to `/u/sign_in`
have a separate per-IP limit of 10 requests per minute with a burst of 5.
HTML and JSON submissions share this budget, including query variants.
Loading the sign-in form and requesting a passkey challenge do not consume it.
Excess submissions receive HTTP 429.

The limits use the hostname from the deployment inventory. Apps on the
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

The **Publish application image** workflow runs after a successful
**Application checks** run for a push to `master` in
`historyforge/historyforge`. It verifies that GitHub associates the exact checked
commit with a pull request merged into that branch. Direct pushes and pull
request checks do not publish. The release job builds for `linux/amd64`, runs
`bin/image-smoke`, and pushes the tested image as
`ghcr.io/historyforge/historyforge:COMMIT-linux-amd64`, where `COMMIT` is the
full source SHA. The job summary gives the immutable image digest. Reruns
reuse existing release tags. Publication does not deploy to any site.

After publication, the `latest` job checks the current tip of `master`. If it
matches the checked commit, the job tags the same image as
`ghcr.io/historyforge/historyforge:latest` and verifies that both digests match.
Only one job updates this tag at a time. If `master` has moved on, the older
release keeps its commit tag and the job leaves `latest` unchanged. Rerunning
the workflow for the current tip can repair a failed tag update without a rebuild.

The workflow uses its job-scoped GitHub token. The organization must allow
the repository to create and write container packages. GitHub creates the
package with private visibility on the first publish. A package administrator
then needs to make **historyforge** public in its package settings so deployment
coordinators and Dokku hosts can pull anonymously. If the package already
exists, confirm that `historyforge/historyforge` has write access under
**Manage Actions access**. Keep prior releases available for recovery.
See [GitHub's container registry setup guide](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry).

To publish your own build, authenticate to your registry and use the local
tool independently of deployment.

```sh
bin/image-publish ghcr.io/yourname/historyforge
```

The local tool requires a clean committed checkout and returns the digest of
an existing commit/platform tag. If the release is missing, it runs
`bin/check`, builds and smoke-tests the image, then pushes it. Use a separate
repository for local builds you intend to publish.

## Configure and deploy a fleet

Copy `config/deploy.example.json` to ignored `config/deploy.json`. Set
`"image": "ghcr.io/historyforge/historyforge"` and list installations in rollout
order, each with a unique name, SSH host alias, Dokku app, and public HTTPS URL.
Use an SSH shell account that can run `dokku`.

```sh
bin/deploy                 # Deploy the current checkout's HEAD to the fleet.
bin/deploy canary          # Deploy it to the canary alone.
bin/deploy --revision 4b41c6e9 canary  # Deploy a prior published commit.
bin/deploy ghcr.io/historyforge/historyforge@sha256:REPLACE_WITH_64_HEX_DIGEST canary
```

The default and `--revision` forms resolve a local Git commit to its
`COMMIT-linux-amd64` tag in the configured public GHCR repository. The
coordinator reads the manifest digest over HTTPS without Docker or a registry
login. Wait for the publisher if the release is missing. A registry failure
or an invalid revision stops the command before it connects to an installation.
For another registry, use an explicit digest matching the configured
repository and configure registry credentials on each host if needed.
Use `bin/deploy` in place of the former `bin/deploy --publish` command.

To migrate from another registry, record the currently verified digest from
each installation and keep a separate inventory file pointing at the old
repository. Wait for a public GHCR release, update the primary inventory's
`image` value, and verify the new release on a canary before deploying it to
other sites. Preserve the coordinator state directory and the same host/app
identities. To roll back to a release from the old registry, use the saved
inventory and digest from that registry.

```sh
DEPLOY_CONFIG=config/deploy-legacy.json bin/deploy \
  your-registry/historyforge@sha256:REPLACE_WITH_64_HEX_DIGEST canary
```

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

Add the site to `config/deploy.json` with a name such as `canary`. From a
checkout whose release is available in GHCR, deploy to that entry alone.

```sh
bin/deploy canary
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

Use `--keep-demo-running` to leave a demo running for a presentation or
troubleshooting.

```sh
bin/deploy --keep-demo-running demo
```

A failed shutdown makes the deploy command fail and blocks further rollout
if the demo is the canary. If HTTPS verification passed, the coordinator still
records the release as the last successful digest and reports `stop_failed`.

If the test installation shares a server or database cluster with live sites,
its resource use can affect them. Use separate infrastructure for load tests or
disruptive recovery experiments.

## Advanced: recovery and deployment validation

To recover an installation, redeploy a retained digest with `bin/deploy` or
choose a previously published local commit with `bin/deploy --revision`.
The proxy policy still comes from the deploy checkout.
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

## Upgrading media search

For the release containing migration `20261224000000`, pause edits and imports
of photographs, audio, video and narratives before deploying. Keep them paused
until all web and worker processes run the new release. Older processes can
write building names and addresses back into the shared search text.

The migration rebuilds the search text for every media record from its own
content and linked people. It leaves timestamps and attachments alone. Allow
time for this work on the canary. The new search looks up linked buildings
using the reader's current permissions. Check that a term found only in a
draft building's address matches for a reviewer and disappears for a guest.
The same published item should still match its own caption for both readers.

An image rollback leaves the rebuilt text in place. Old code will miss
building-only matches and can mix building terms back into the index on save.
If old code has written media since the migration, keep edits paused and
rebuild the search text with the new release before resuming public search.
The migration does not automatically run again on redeploy.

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
