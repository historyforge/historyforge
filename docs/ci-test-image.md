# CI dependency image

The six Rails jobs try the public test image at `ghcr.io/historyforge/historyforge-ci`. They use the tag for the exact Dockerfile and dependency fingerprint, which includes the Ruby and JavaScript manifests and lockfiles and the CI Docker build context rules. The `stable` tag is available for inspection and manual testing.

The image contains only the test toolchain and dependencies. CI streams the tracked checkout into the image's working directory alongside the baked dependencies. Each Rails job checks the Ruby bundle, prepares a fresh test database on its own PostgreSQL service, and runs its assigned specs through `bin/ci-check`. Only **Other Rails specs** runs `zeitwerk:check`.

**Build test assets** runs `yarn build` once with test settings and uploads `app/assets/builds` for all six Rails jobs. Each group downloads the same workflow artifact into its checkout. Container jobs mount only that directory read-only alongside the tracked checkout. A full rerun replaces the artifact, and a Rails job retry reuses the artifact from the same workflow run. If the artifact has expired, rerun the full workflow to rebuild it. Local `bin/check` and JavaScript lint and tests use their existing workflows.

## First publication

1. Merge the CI workflow and image definition to `master`. The **Publish CI dependency image** workflow builds and publishes from that branch. It also supports a manual run from `master` for refreshing base images and system packages.
2. In the organization package settings, make the `historyforge-ci` container package public once the first image is published. Fork pull requests pull it anonymously. Only the publisher needs package write permission.

## Pull failures

The hosted runner installs dependencies only when Docker reports a missing manifest for the requested fingerprint. This can happen when a pull request changes dependencies before the corresponding image has been published from `master`.

Authorization failures, network errors, missing layers and unrecognized errors fail the job with Docker's original diagnostic. For `unauthorized` or `denied`, check that the package is public and that the exact tag can be pulled anonymously.

The image is dedicated to tests. Production images and deployments use their existing workflows.
