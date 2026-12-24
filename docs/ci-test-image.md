# CI dependency image

The six Rails jobs try the public test image at `ghcr.io/historyforge/historyforge-ci`. They use the tag for the exact Dockerfile and dependency fingerprint, which includes the Ruby and JavaScript manifests and lockfiles and the CI Docker build context rules. The `stable` tag is available for inspection and manual testing.

The image contains only the test toolchain and dependencies. CI streams the tracked checkout into the image's working directory alongside the baked dependencies. Each job prepares a fresh test database on its own PostgreSQL service, then runs its normal `bin/check` group. Ruby gems and Yarn packages are checked against the checkout before use.

## First publication

1. Merge the CI workflow and image definition to `master`. The **Publish CI dependency image** workflow builds and publishes from that branch. It also supports a manual run from `master` for refreshing base images and system packages.
2. In the organization package settings, make the `historyforge-ci` container package public once the first image is published. Fork pull requests pull it anonymously. Only the publisher needs package write permission.
3. A missing fingerprint or private package produces a notice and uses the hosted runner setup. This covers the first run and dependency changes in pull requests. Other pull errors and container test failures surface as job failures.

The image is dedicated to tests. Production images and deployments use their existing workflows.
