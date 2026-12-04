# upcloud-ccm changelog

All notable changes to this chart will be documented in this file. Format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the chart
uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.5.1] - 2026-12-04

### Security

- **Default image `v1.2.3-ankra.7`**, pinned by digest: the same source and
  patches as `v1.2.3-ankra.6`, rebuilt with Go 1.26.11 (GO-2026-6859) on
  Alpine 3.24.4. Values that set `images.ccm.*` keep what they set.

## [0.5.0] - 2026-11-30

### Upgrading

- **The default image changes** from stock
  `ghcr.io/upcloudltd/cloud-controller-manager` v1.2.3 to Ankra's signed build
  of the same upstream commit,
  `ghcr.io/ankraio/images/upcloud-cloud-controller-manager:v1.2.3-ankra.6`
  (pinned by its multi-arch digest). Values that set `images.ccm.*`
  explicitly keep what they set. To stay on stock, set
  `images.ccm.repository: upcloudltd/cloud-controller-manager`,
  `images.ccm.tag: v1.2.3` and `images.ccm.digest` to the stock digest or
  `""`. A stock repository with the chart's default digest left in place is
  refused at render time, since that digest only exists in Ankra's
  repository.
- **`private-network` with the stock image now fails to render.** If you set
  `ccmConfig.loadBalancerBackendAddressSource: private-network` and pin the
  stock image, the install already served 503s; switch to the default image
  or to `node-internal-ip`.
- **Credential variables are renamed to the ones the controller reads.** The
  chart now sets `UPCLOUD_API_USER` / `UPCLOUD_API_PASSWORD` /
  `UPCLOUD_API_TOKEN`; `UPCLOUD_USERNAME` / `UPCLOUD_PASSWORD` are gone (the
  controller never read them). Installs that wired a token through
  `extraEnv` keep working: a variable already in `extraEnv` is not rendered
  twice. You can move that token to `credentials.token`, or to the `token`
  key of `credentials.existingSecret`, and drop the `extraEnv` entry.
- **The ClusterRole loses its Secrets rule.** Nothing in the controller
  needed it. If you reused this ServiceAccount for something that reads
  Secrets, grant that separately.
- **Metrics scraping identities.** With a ServiceMonitor or PodMonitor
  enabled, the chart now renders a `<release>-upcloud-ccm-metrics-reader`
  ServiceAccount, a token Secret for it in the monitor's namespace, and a
  ClusterRole allowing `get` on `/metrics`. The ServiceMonitor sends that
  token through `authorization` instead of `bearerTokenFile`.

### Security

- **Default image carries the known fixes.** Stock v1.2.3 ships grpc 1.65.0
  (CVE-2026-33186) and golang.org/x/crypto 0.36.0 (CVE-2026-56854) and lacks
  the PLA-945 load balancer convergence fix (a production load balancer that
  forwarded nothing for 43 minutes). `v1.2.3-ankra.6` raises both modules,
  carries the fix and the `loadBalancerBackendAddressSource` patch, and is
  signed with cosign by `charts-upcloud-ccm-image.yml` on `main`.
- **No cluster-wide Secret access.** The ClusterRole granted get/list/watch on
  every Secret in the cluster. Upstream v1.2.3 and both Ankra patches read no
  Secret (credentials come from environment variables, and
  `--use-service-account-credentials` uses the TokenRequest API), so the rule
  is dropped.

### Fixed

- **`credentials.username` / `credentials.password` never reached the
  controller.** The chart exported them as `UPCLOUD_USERNAME` /
  `UPCLOUD_PASSWORD`, but the CCM reads `UPCLOUD_API_USER` /
  `UPCLOUD_API_PASSWORD`, so a chart-managed username and password left the
  controller failing with "UpCloud user credentials not set".
- **Metrics scrapes were refused.** The secure port delegates authentication
  and authorisation to the apiserver, but the CCM had neither
  `system:auth-delegator` nor `extension-apiserver-authentication-reader`.
  Both are now bound (`metrics.authDelegation.enabled`, on with
  `rbac.create` and `metrics.enabled`).
- **`artifacthub.io/images` listed v1.2.1 and `registry.k8s.io/kubectl`**;
  it now lists exactly what renders by default, with digests.

### Added

- **`credentials.token` / `credentials.tokenKey`**: UpCloud API token auth as
  a first-class option. With a token, username and password are optional.
  An `existingSecret` may carry a token, or a username and password; each
  key is referenced as optional. The README documents a least-privilege
  sub-account for the CCM.
- **`metrics.serviceMonitor.authorization` / `metrics.podMonitor.authorization`**
  and **`metrics.reader.create`** (see Upgrading).
- **`tests.image.digest`**: the helm test image (`alpine/k8s:1.31.13`) is
  pinned by digest.

## [0.4.0] - 2026-08-30

### Fixed

- **`ccmConfig.nodeScopeSelector` was silently dropped**: the ConfigMap
  template rendered only `clusterName`, `clusterID`, `loadBalancerPlan` and
  `loadBalancerMaxBackendMembers`, so a `nodeScopeSelector` set in values never
  reached the controller. The CCM has always supported the key, and anything
  relying on it - restricting which nodes the CCM manages, and which nodes are
  enrolled as LoadBalancer backends - was quietly a no-op. It now renders, and
  the key is documented in `values.yaml` and the schema.

  This is behaviour-changing for anyone who set it: the selector starts being
  honoured, which is what they asked for but not what they were getting.

### Added

- **`ccmConfig.loadBalancerBackendAddressSource`**: selects where a
  LoadBalancer backend member's address comes from - `node-internal-ip`
  (default, unchanged behaviour) or `private-network`, the node's address on
  the SDN private network the load balancer is attached to.

  `private-network` is for clusters whose node InternalIP is not an address a
  load balancer can reach, which is the case when the cluster advertises an
  overlay address (a WireGuard mesh spanning zones, say) as the node IP. With
  the default, members are accepted by the API but never pass a health check,
  so the Service is assigned an `EXTERNAL-IP`, the CCM logs
  `EnsuredLoadBalancer`, and the load balancer then serves 503 or refuses
  connections.

  The key needs a CCM build carrying the backend-address-source patch
  (`images/upcloud-ccm` in this repository); the stock upstream image parses
  its config non-strictly and ignores the key.

## [0.3.2] - 2026-07-26

### Fixed

- **helm test image**: `registry.k8s.io/kubectl` is a distroless image with no
  shell, but the connection test runs a `/bin/sh` script, so `helm test`
  containers could never start. The test image now defaults to
  `docker.io/alpine/k8s:1.31.13` (kubectl + shell, amd64/arm64).

## [0.3.1] - 2026-07-19

### Fixed

- **Unschedulable on k3s**: control-plane pinning previously relied on an
  exact-match `nodeSelector: {node-role.kubernetes.io/control-plane: ""}`. That
  empty-string value is the kubeadm convention; k3s labels its server node
  `node-role.kubernetes.io/control-plane: "true"`, so the selector never matched
  and the CCM stayed `Pending` forever — which meant no `Service type:
  LoadBalancer` ever got an address. Pinning now uses
  `affinity.nodeAffinity` with `operator: Exists`, which matches the label
  regardless of value, and the default `nodeSelector` is empty (`{}`). Works on
  both kubeadm and k3s.

## [0.3.0] - 2026-06-28

### Fixed

- **PodMonitor scrape auth**: removed the invalid empty `bearerTokenSecret`
  (`name: ""`, `key: ""`) that broke HTTPS scrapes. The block is now opt-in via
  `metrics.podMonitor.bearerTokenSecret.{name,key}` and omitted by default.
- **helm test RBAC**: the test pod now runs under a dedicated
  `<release>-test` ServiceAccount bound to a namespaced Role granting only
  `get/list/watch` on `deployments` and `pods`, instead of reusing the
  cluster-privileged CCM ServiceAccount (which lacked those rights and made
  `helm test` fail).
- **`automountServiceAccountToken`**: the Deployment now honors
  `serviceAccount.automountServiceAccountToken` instead of hardcoding `true`.
- **Metrics bind address**: `--bind-address=0.0.0.0` is now forced when either
  `serviceMonitor.enabled` or `podMonitor.enabled` is set (previously only
  ServiceMonitor).

### Changed

- README requirements and the values reference now correctly document
  `serviceAccount.create` and `rbac.create` defaulting to `true` (external-CCM
  setup), matching `values.yaml`.
- Added a chart `icon` and a `helm repo add` link for ArtifactHub; removed the
  broken dashboard screenshot reference and the empty `signKey` annotation.

## [0.2.0] - 2026-05-22

### Added

- **Observability**: opt-in `PrometheusRule` with recommended alerts
  (`UpCloudCCMDown`, `UpCloudCCMLeaderElectionFlapping`,
  `UpCloudCCMReconcileErrors`, `UpCloudCCMPodCrashLooping`),
  `PodMonitor` (alternative to ServiceMonitor for direct pod scraping),
  and a pre-canned Grafana dashboard ConfigMap discovered by the
  kube-prometheus-stack Grafana sidecar.
- **helm test hook**: a `kubectl rollout status` pod that validates the
  CCM Deployment after install/upgrade.
- **Pod-spec passthroughs**: `hostAliases`, `dnsConfig`,
  `runtimeClassName`, `schedulerName`, `fsGroupChangePolicy`
  (default `OnRootMismatch`), `terminationMessagePolicy`
  (default `FallbackToLogsOnError`).
- **New overlay**: [`values-examples/observability.yaml`](values-examples/observability.yaml)
  drops in the full kube-prometheus-stack observability bundle.
- **Chart metadata**: artifacthub.io `category`, `images`, `recommendations`,
  `screenshots`, and rich `changes` annotations.
- **helm-unittest suites** covering the new templates.

### Changed

- `.helmignore` anchors `tests/` / `values-examples/` / `CHANGELOG.md` to the
  chart root (leading `/`) so `templates/tests/test-connection.yaml` actually
  ships in the chart tarball.
- `values.schema.json` extended with `dashboard`, `tests`, pod-spec passthrough
  fields.

## [0.1.0] - 2026-05-22

### Added

- Initial release of the `upcloud-ccm` Helm chart packaging
  `ghcr.io/upcloudltd/cloud-controller-manager`.
- HA defaults: `replicaCount=2` + `--leader-elect=true`, rolling update with
  `maxUnavailable: 0`, PodDisruptionBudget, topology spread, soft pod
  anti-affinity.
- Hardened pod & container security contexts (`runAsNonRoot`, read-only root
  fs, dropped capabilities, `seccompProfile: RuntimeDefault`).
- Liveness/readiness probes targeting the CCM `/healthz` over HTTPS.
- Optional Prometheus Operator integration (`metrics.serviceMonitor.enabled`).
- Optional NetworkPolicy (`networkPolicy.enabled`).
- `values.schema.json` enforcing `ccmConfig.clusterID`, `loadBalancerPlan`
  enum, and credentials shape.
- Bitnami-pattern image overrides (`global.imageRegistry`, per-image
  `registry/repository/tag/digest`) for air-gapped installs.
- `helm-unittest` test suite under `tests/`.
