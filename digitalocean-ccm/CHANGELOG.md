# digitalocean-ccm changelog

All notable changes to this chart will be documented in this file. Format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the chart
uses [Semantic Versioning](https://semver.org/).

The chart's `appVersion` tracks upstream
[`digitalocean/digitalocean-cloud-controller-manager`](https://github.com/digitalocean/digitalocean-cloud-controller-manager)
releases. `scripts/sync-upstream.sh do-ccm` re-vendors the release manifest
under `vendor/<version>/` and bumps the chart.

## [Unreleased]

## [0.2.0] - 2026-11-30

### Changed

- **CCM v0.1.73** (was v0.1.69), pinned by digest
  (`sha256:ac9eebb6…f305f5`, the multi-arch index on Docker Hub). Upstream
  changes in between:
  - v0.1.70: uses the `doks.digitalocean.com/node-network-type` label to tell
    public from private-only nodes when retrying a LoadBalancer sync.
  - v0.1.71: Go 1.27, Kubernetes 1.37.0 libraries, godo v1.208.0.
  - v0.1.72: a node is admitted as a LoadBalancer target only once it is
    `Ready` (and, on DOKS, once its critical-components taint is gone);
    nodes already admitted stay in the target set.
  - v0.1.73: Go 1.27.4, Kubernetes 1.37.2 libraries.

  No flag, RBAC or manifest change upstream between v0.1.69 and v0.1.73
  (the vendored manifests differ only in the image tag).
- **Update strategy stops the old pod first** (`maxSurge: 0`,
  `maxUnavailable: 1`, was `1`/`0`). With `leaderElect: false` two CCMs must
  never run at once, and on the host network a surge pod on the same node
  cannot bind the secure port. The CCM is briefly absent during a rollout;
  nothing in the data path depends on it being up.

### Security

- **Node RBAC narrowed.** The ClusterRole granted `"*"` on `nodes`, as
  upstream's manifest does. It now lists the verbs the CCM's node,
  node-lifecycle, route and service controllers use: `get`, `list`, `watch`,
  `update`, `patch`, `delete`. A CCM never creates Node objects.
- **Non-root.** The pod runs as the image's distroless `nonroot` user
  (`runAsNonRoot: true`, `runAsUser`/`runAsGroup: 65532`). The image already
  ran as 65532; this makes the kubelet refuse an image that would run as
  root. `hostNetwork: true` stays, as upstream: the CCM has to reach the API
  server before the CNI is up.

### Added

- **Liveness and readiness probes** on `GET /healthz` (HTTPS) of the CCM's
  secure port, set explicitly with `--secure-port=<securePort>`
  (default `10258`, the cloud-provider default, so the listening port does
  not change). `/healthz` is on the cloud-provider framework's
  always-allowed path list, so the kubelet needs no credentials. Disable a
  probe with `livenessProbe.enabled: false` / `readinessProbe.enabled: false`.
- `values.schema.json` (credentials, image, replica, probe and port fields).
- `.helmignore`, so `vendor/` (every vendored upstream manifest), `tests/`
  and this file stay out of the published package. No template reads
  `vendor/`.

### Upgrading

- Nothing to do for the default install. To move the port, change
  `securePort` rather than adding `--secure-port` to `extraArgs` (the probes
  follow `securePort`).
- If you override `updateStrategy`, check it: a surge rollout with
  `leaderElect: false` runs two active CCMs for a moment.
- `podSecurityContext` / `securityContext` overrides replace the defaults
  wholesale; keep `runAsNonRoot: true` in yours.

## [0.1.2] - 2026-08-31

### Changed

- CCM v0.1.69 (upstream sync).

## [0.1.1] - 2026-07-23

### Changed

- CCM v0.1.68 for private-IP-only droplet handling.

### Added

- `vpcID`, exported as `DO_CLUSTER_VPC_ID`, for LoadBalancer provisioning on
  custom-VPC clusters.

## [0.1.0] - 2026-07-06

### Added

- Initial chart, vendored from the upstream release manifests.
