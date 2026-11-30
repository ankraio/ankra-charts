# Changelog

All notable changes to this chart will be documented in this file.

This project adheres to [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and the chart version follows [SemVer 2.0.0](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.0] - 2026-11-30

### Security

- **Tunnel ClusterRoles are no longer aggregated into `view`/`edit`/`admin`
  by default.** The nine per-CRD viewer/editor/admin ClusterRoles carried the
  `rbac.authorization.k8s.io/aggregate-to-*` labels while the template comment
  said they were "NOT bound": aggregation is a binding, so every user with the
  built-in `edit` role in any namespace could create `Tunnel`s and publish that
  namespace's Services to the internet. The labels now render only with the
  new `rbac.aggregateToDefaultRoles: true`; the roles themselves still render
  (`rbac.aggregateClusterRoles`) for you to bind explicitly.

### Changed

- Upstream [adyanth/cloudflare-operator](https://github.com/adyanth/cloudflare-operator/releases/tag/v0.14.0)
  0.13.1 -> **0.14.0**, re-vendored with `scripts/sync-upstream.sh cloudflare
  v0.14.0` (supersedes the automated #44): Go toolchain and runtime CA bundle
  refresh, and configurable Cloudflare secret key names (`apiTokenKey`,
  `apiKeyKey`, `emailKey`; the upper-case `CLOUDFLARE_API_TOKEN` /
  `CLOUDFLARE_API_KEY` fields are deprecated and lose their CRD defaults).
  The manager's RBAC is unchanged.
- Image pinned by digest
  (`sha256:0550508c64096793e692189dcd7b05842f189d6ad179026359ce0a7409689582`,
  the multi-arch index of `0.14.0`).

### Fixed

- **NetworkPolicy** (opt-in): the conversion webhook and the probe port are
  admitted from any source, because the kube-apiserver and the kubelet are not
  pods and the previous `namespaceSelector: {}` did not match them on CNIs
  that enforce it; egress to the API server and `api.cloudflare.com` also
  covers IPv6.
- `values-examples/production.yaml` and `air-gapped.yaml` set
  `images.manager.digest: ""`, which silently dropped the digest pin they
  described; they now keep the chart's pinned digest.

### Added

- README **Security** section: the cluster-wide Secret/ConfigMap/Service/
  Deployment rights are upstream's design (it writes tunnel credentials and
  runs cloudflared in each tunnel's namespace; 0.14.0 has no namespaced mode),
  who can create tunnels, and exactly what the NetworkPolicy allows.

### Upgrading

- If namespace editors were meant to create tunnels through the built-in
  `edit`/`admin` roles, set `rbac.aggregateToDefaultRoles: true`; otherwise
  bind `<fullname>-tunnels-editor` (and the other eight) to the people who should.
  Kubernetes drops the aggregated rules from `view`/`edit`/`admin` as soon as
  the labels are gone; existing `Tunnel` objects are untouched.
- CRDs are updated in place (they keep `helm.sh/resource-policy: keep`);
  existing resources stay valid.

## [0.2.0] - 2026-06-28

### Fixed

- **Bring-your-own webhook TLS**: the `cert-manager.io/inject-ca-from`
  annotation is now only rendered on the CRDs when `webhook.certManager.enabled`
  is `true`. Previously, disabling cert-manager and supplying
  `webhook.existingSecretName` left the CRDs pointing at a Certificate that was
  never created, breaking the `ClusterTunnel` conversion webhook. The gating is
  applied in both the templates and `scripts/sync-upstream.sh` so it survives
  re-vendoring.
- **Sample ClusterTunnel `accountId`**: the optional sample now renders a real
  account ID via `sampleClusterTunnel.accountId` (falling back to
  `credentials.accountId`), and template validation fails fast when neither is
  set instead of rendering an empty `accountId`.
- **`automountServiceAccountToken`**: the Deployment now honors
  `serviceAccount.automountServiceAccountToken` instead of hardcoding `true`.

### Changed

- Added a chart `icon` and brought ArtifactHub metadata to parity with the
  sibling charts (`category`, `licenses`, `artifacthub.io/category`,
  `prerelease`, `containsSecurityUpdates`, `images`, `recommendations`,
  maintainer URL, `helm repo add` link).
- Corrected the README and `NOTES.txt`: only `ClusterTunnel` registers a
  conversion webhook, and the post-install check no longer references a
  non-existent APIService.

## [0.1.0] - 2026-05-22

### Added

- Initial release packaging
  [`adyanth/cloudflare-operator`](https://github.com/adyanth/cloudflare-operator)
  v0.13.1 as a Helm chart.
- Four `networking.cfargotunnel.com` CRDs (`Tunnel`, `ClusterTunnel`,
  `TunnelBinding`, `AccessTunnel`) installed with
  `helm.sh/resource-policy: keep` and a `crds.install` opt-out toggle.
- Full RBAC: manager `ClusterRole` + binding, leader-election `Role` +
  binding, metrics auth/reader `ClusterRole`s, and aggregate viewer / editor
  / admin `ClusterRole`s for each tunnel CRD (`rbac.aggregateClusterRoles`).
- cert-manager-backed conversion-webhook serving certificate, with optional
  self-signed `Issuer` or an external `Issuer` / `ClusterIssuer` reference.
- Secondary cert-manager `Certificate` for the secure metrics endpoint.
- Optional chart-managed Cloudflare API `Secret` or reuse of an
  externally-managed one (default: reuse `cloudflare-secrets`).
- Optional `ClusterOriginIssuer` + Origin CA `Secret` templates for
  integration with the upstream
  [cloudflare/origin-ca-issuer](https://github.com/cloudflare/origin-ca-issuer)
  Helm chart (installed separately).
- Optional sample `ClusterTunnel` custom resource for quickstart.
- HA defaults: leader election, `PodDisruptionBudget`, topology spread
  constraints, soft pod anti-affinity, rolling update with `maxUnavailable: 0`.
- Hardened security context (non-root, read-only rootfs, drop all
  capabilities, `seccompProfile: RuntimeDefault`).
- Liveness, readiness and (opt-in) startup probes.
- Optional `Service` and `ServiceMonitor` for Prometheus Operator scraping.
- Optional `NetworkPolicy` template restricting ingress to the webhook /
  metrics ports and egress to DNS + kube-apiserver + Cloudflare API.
- `global.imageRegistry`, `imagePullSecrets`, and digest pinning for
  air-gapped supply-chain hardening.
- `values.schema.json` enforcing the credential / webhook / sample-CR
  invariants the helper templates depend on.
- `helm-unittest` suites under `tests/`.

[Unreleased]: https://github.com/ankra-io/platform/compare/cloudflare-operator-0.1.0...HEAD
[0.1.0]: https://github.com/ankra-io/platform/releases/tag/cloudflare-operator-0.1.0
