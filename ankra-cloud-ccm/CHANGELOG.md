# ankra-cloud-ccm changelog

All notable changes to this chart will be documented in this file. Format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the chart
uses [Semantic Versioning](https://semver.org/).

The chart is maintained in [`ankraio/ankra-cloud-ccm`](https://github.com/ankraio/ankra-cloud-ccm)
(`charts/ankra-cloud-ccm`) and copied here for each release; `appVersion` is the
controller image tag it installs.

## [Unreleased]

## [0.1.2] - 2026-11-30

### Security

- The ClusterRole no longer grants `serviceaccounts` create/get or
  `serviceaccounts/token` create. The controller runs every controller with the
  pod's own ServiceAccount (the chart never sets
  `--use-service-account-credentials`), so it never used them, and they let
  whoever controls the pod mint a token for any ServiceAccount in the cluster.
  Source: ankraio/ankra-cloud-ccm#11.

### Added

- `values.schema.json` types every value the chart reads; unknown keys are
  still accepted.
- helm-unittest suites for the RBAC and the Deployment (`tests/`, left out of
  the package).

### Upgrading

- Nothing to do for a release on the defaults. `extraArgs` that turn
  `--use-service-account-credentials` on now fail to render: the chart has no
  RBAC for per-controller ServiceAccounts, so that mode never worked with it.
  Remove the flag.

## [0.1.1] - 2026-10-11

### Fixed

- Services of type LoadBalancer get a load balancer again: the controller read the
  zone capabilities' `stage` as a string while the Ankra Cloud API sends a number, so
  every load balancer sync failed (ankraio/ankra-cloud-ccm#8).
- A load balancer gets a public IPv4 address only when the Service asks for one.
- Load balancers beyond the API's first page are found.

## [0.1.0] - 2026-09-28

### Added

- First public release of the Ankra Cloud cloud controller manager, provider
  `ankracloud` (image `share.ankra.cloud/library/ankra-cloud-ccm:v0.1.0`,
  linux/amd64 and linux/arm64, distroless, non-root): node initialisation and one
  Ankra load balancer per Service of type LoadBalancer, or members on a combined
  edge.
