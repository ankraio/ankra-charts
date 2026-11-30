# upcloud-ccm

[![Helm chart](https://img.shields.io/badge/helm-chart-blue)](../README.md) ![Apache 2.0](https://img.shields.io/badge/license-Apache--2.0-blue)

UpCloud Cloud Controller Manager packaged as a Helm chart, with leader
election, hardened pod security defaults, optional ServiceMonitor, and an
opt-in NetworkPolicy.

By default it runs Ankra's signed build of upstream v1.2.3,
`ghcr.io/ankraio/images/upcloud-cloud-controller-manager:v1.2.3-ankra.6`
(pinned by digest; see [Image](#image)). UpCloud's stock image stays
selectable.

## TL;DR

```bash
# Generate a stable cluster ID once and pin it in your values file.
uuidgen

helm install upcloud-ccm ./charts/upcloud-ccm -n kube-system \
  --set ccmConfig.clusterID="$(uuidgen)" \
  --set credentials.token="$UPCLOUD_TOKEN"
```

Then annotate every node with its UpCloud VM and Private Network UUIDs (see
[NEXT STEPS](#next-steps) below). Without these annotations the CCM cannot
match Kubernetes nodes to UpCloud infrastructure.

## Requirements

| Requirement | Notes |
|---|---|
| Kubernetes | `>= 1.27` (enforced by `Chart.yaml`'s `kubeVersion`) |
| Cluster role | The chart renders its own ClusterRole + ClusterRoleBinding by default (`rbac.create=true`), targeting the external-CCM setup (K3s `--disable-cloud-controller` / vanilla Kubernetes). Set `rbac.create=false` if your cluster already ships CCM RBAC. |
| Service account | The chart creates the ServiceAccount by default (`serviceAccount.create=true`). Set `serviceAccount.create=false` if your cluster pre-creates the `cloud-controller-manager` SA. |
| Credentials | An UpCloud API token (preferred), or an API username and password. Use a dedicated sub-account; see [Credentials](#credentials). |
| Cluster ID | A stable, unique string (UUID recommended). Required. |

## Install

### K3s (defaults work out of the box)

```bash
helm install upcloud-ccm ./charts/upcloud-ccm -n kube-system \
  --set ccmConfig.clusterID=<your-stable-uuid> \
  --set credentials.token=<upcloud-api-token>
```

### Vanilla Kubernetes (create SA + RBAC yourself)

```bash
helm install upcloud-ccm ./charts/upcloud-ccm -n kube-system \
  --set ccmConfig.clusterID=<your-stable-uuid> \
  --set credentials.token=<upcloud-api-token> \
  --set serviceAccount.create=true \
  --set rbac.create=true
```

### With an externally-managed Secret (e.g. External Secrets Operator)

```bash
helm install upcloud-ccm ./charts/upcloud-ccm -n kube-system \
  --set ccmConfig.clusterID=<your-stable-uuid> \
  --set credentials.create=false \
  --set credentials.existingSecret=upcloud-api-credentials
```

The Secret may hold a `token` key, or `username` and `password` keys (key
names are configurable with `credentials.tokenKey` / `usernameKey` /
`passwordKey`). Each is referenced as optional; when a token is present the
controller uses it.

## Credentials

The controller authenticates to the UpCloud API with a token
(`UPCLOUD_API_TOKEN`) or with a username and password (`UPCLOUD_API_USER`,
`UPCLOUD_API_PASSWORD`), preferring the token. The chart sets exactly these
variables from `credentials.*`.

Do not give the CCM your main account. Create a sub-account for it:

1. In the UpCloud Control Panel, add a sub-account (People > Add) used only
   by this cluster. Allow API connections, turn off Control Panel access,
   and restrict API access to the cluster's egress addresses.
2. Scope its access, as far as the Control Panel's permissions allow, to
   what a cloud controller uses: this cluster's servers and private
   network(s) (to match nodes and resolve backend addresses) and managed
   load balancers. No billing, no storage, no other servers. The CSI driver
   gets its own, storage-only sub-account.
3. Create an API token for the sub-account with an expiry, and pass it as
   `credentials.token` or under the `token` key of `credentials.existingSecret`.
   Rotate by replacing the Secret and restarting the Deployment.

The chart's ClusterRole grants no access to Kubernetes Secrets: the
controller never reads one, the credentials arrive as environment variables.

## Image

| | Default (`v1.2.3-ankra.6`) | Stock upstream (`v1.2.3`) |
|---|---|---|
| Repository | `ghcr.io/ankraio/images/upcloud-cloud-controller-manager` | `ghcr.io/upcloudltd/cloud-controller-manager` |
| grpc | raised past CVE-2026-33186 | 1.65.0 (vulnerable) |
| golang.org/x/crypto | raised past CVE-2026-56854 | 0.36.0 (vulnerable) |
| Load balancer convergence fix (PLA-945) | yes | no |
| `ccmConfig.loadBalancerBackendAddressSource: private-network` | honoured | silently ignored |
| Signature | cosign keyless, `ankraio/ankra-charts` workflow `charts-upcloud-ccm-image.yml` on `main` | none |

The default build is upstream v1.2.3 with the patches in
[`images/upcloud-ccm`](../images/upcloud-ccm) applied. Verify it with:

```bash
cosign verify ghcr.io/ankraio/images/upcloud-cloud-controller-manager@sha256:f2cc871ea170395f9f1c73b7c66d004df08ab2e6f7c4246591211fad82401d8d \
  --certificate-identity https://github.com/ankraio/ankra-charts/.github/workflows/charts-upcloud-ccm-image.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

To run stock upstream instead:

```yaml
images:
  ccm:
    repository: upcloudltd/cloud-controller-manager
    tag: v1.2.3
    digest: "sha256:06143ab7798bdd1d432eb8edfeacd4a5e2bbc4c99f2cb129d541fd05f6143768"
```

The chart refuses to render stock with `loadBalancerBackendAddressSource:
private-network` (stock ignores the key, the Service gets an `EXTERNAL-IP`
and the load balancer serves 503), and refuses a stock repository with the
patched build's digest left in place.

## Next steps

1. **Annotate every node** with its UpCloud VM and Private Network UUID. The
   CCM uses these to match Kubernetes nodes to UpCloud infrastructure:

   ```bash
   kubectl annotate node <node-name> \
     infrastructure.cluster.x-k8s.io/upcloud-vm-uuid=<YOUR_UPCLOUD_VM_UUID>

   kubectl annotate node <node-name> \
     infrastructure.cluster.x-k8s.io/upcloud-vm-private-nw-uuid=<YOUR_UPCLOUD_PRIVATE_NETWORK_UUID>
   ```

   UUIDs are visible in the UpCloud Hub or via `upctl server list` /
   `upctl network list`.

2. **Verify** the deployment:

   ```bash
   kubectl -n kube-system rollout status deployment/upcloud-ccm
   kubectl -n kube-system logs -l app.kubernetes.io/name=upcloud-ccm --tail=50
   ```

3. **Test** by exposing a workload as `type: LoadBalancer`. The CCM will
   provision an UpCloud Managed Load Balancer (default plan: `development`)
   and surface its external IP back on the Service.

## Production checklist

The chart ships with sensible defaults for production, but verify these knobs
suit your environment:

- `replicaCount: 2` + `--leader-elect=true` for HA. Bump to 3 on large
  clusters and combine with the `production.yaml` example.
- `podDisruptionBudget.enabled: true` (`minAvailable: 1`).
- `topologySpreadConstraints` + soft pod anti-affinity spread replicas
  across nodes.
- Pod runs as nonroot (`runAsUser: 65532`), read-only root filesystem, all
  capabilities dropped, seccomp `RuntimeDefault`.
- `--profiling=false` and `--contention-profiling=false`.
- Liveness/readiness probes target the CCM secure `/healthz` over HTTPS.
- `metrics.serviceMonitor.enabled` (or `metrics.podMonitor.enabled`) exposes
  the CCM to Prometheus - requires the Prometheus Operator CRDs. See
  [Metrics authentication](#metrics-authentication).
- `metrics.prometheusRule.enabled` renders the recommended alert rules
  (CCM down, leader-election flapping, API errors, crash loop).
- `dashboard.enabled` ships a Grafana dashboard ConfigMap discovered by the
  Grafana sidecar (`grafana_dashboard: "1"`).
- `networkPolicy.enabled` (opt-in) restricts egress and ingress.
- Pod-spec knobs available out of the box: `hostAliases`, `dnsConfig`,
  `runtimeClassName`, `schedulerName`, `fsGroupChangePolicy`,
  `terminationMessagePolicy`.

See [`values-examples/production.yaml`](values-examples/production.yaml) for
a complete production overlay and
[`values-examples/observability.yaml`](values-examples/observability.yaml)
for a full kube-prometheus-stack-compatible setup.

## Observability

The chart ships three opt-in observability resources:

| Resource | Value flag | Purpose |
|---|---|---|
| `ServiceMonitor` | `metrics.serviceMonitor.enabled` | Prometheus Operator scrapes the headless metrics Service. |
| `PodMonitor` | `metrics.podMonitor.enabled` | Alternative - scrapes pods directly without a Service. |
| `PrometheusRule` | `metrics.prometheusRule.enabled` | Recommended alerts (see below). |
| Grafana dashboard | `dashboard.enabled` | ConfigMap auto-discovered by the kube-prometheus-stack Grafana sidecar. |

### Metrics authentication

`/metrics` is served on the CCM's secure port and is not anonymous: the CCM
checks each request with a TokenReview and a SubjectAccessReview against the
apiserver (only `/healthz`, `/readyz` and `/livez` are always allowed). For
that to work the chart renders, with `rbac.create` and `metrics.enabled`:

- a ClusterRoleBinding of the CCM ServiceAccount to `system:auth-delegator`;
- a RoleBinding in `kube-system` to `extension-apiserver-authentication-reader`.

When a ServiceMonitor or PodMonitor is enabled it also renders a scrape
identity (`metrics.reader.create`): a ServiceAccount
`<release>-upcloud-ccm-metrics-reader` allowed only `get` on `/metrics`, and a
token Secret for it in the monitor's namespace. The monitors send that token
through `authorization` (the ServiceMonitor no longer uses the deprecated
`bearerTokenFile`). To scrape with your own identity, set
`metrics.serviceMonitor.authorization` / `metrics.podMonitor.authorization`
(or `metrics.reader.create: false`). Your Prometheus Operator needs read
access to Secrets in the monitor's namespace, as kube-prometheus-stack has.

### Bundled alerts

| Alert | Severity | Trigger |
|---|---|---|
| `UpCloudCCMDown` | critical | No Prometheus target Up for >5m. |
| `UpCloudCCMLeaderElectionFlapping` | warning | Leader changes >6/h for 10m. |
| `UpCloudCCMReconcileErrors` | warning | >5 UpCloud API errors in 5m, sustained 10m. |
| `UpCloudCCMPodCrashLooping` | critical | >3 restarts in 15m, sustained 5m. |

Tune severities, durations and add `extraRules:` via
`metrics.prometheusRule.alerts.*` / `metrics.prometheusRule.extraRules`.

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Nodes stuck `NotReady` with `node.cloudprovider.kubernetes.io/uninitialized` | CCM cannot reach UpCloud API or node lacks `upcloud-vm-uuid` annotation | Check pod logs; verify the two annotations on every node. |
| LoadBalancer Service stays `pending` | `loadBalancerPlan` exhausted in account, or `loadBalancerMaxBackendMembers` exceeded | Bump plan or reduce backends. |
| `helm test upcloud-ccm` fails | Rollout still in progress, or CCM crashing | `kubectl -n kube-system describe deploy upcloud-ccm` and inspect events. |
| PrometheusRule rendered but no alerts fire | `metrics.prometheusRule.labels` does not include the selector your Prometheus uses (kube-prometheus-stack defaults to `release: <release-name>`) | Add `metrics.prometheusRule.labels.release=kube-prometheus-stack` (or your value). |

## Air-gapped installs

Mirror the CCM image to your registry and override. A copy keeps the
digest, so the chart's default digest still applies:

```yaml
global:
  imageRegistry: harbor.internal
images:
  ccm:
    repository: mirror/ankraio/images/upcloud-cloud-controller-manager
```

See [`values-examples/air-gapped.yaml`](values-examples/air-gapped.yaml).

## Sharing credentials with upcloud-csi

The companion [`upcloud-csi`](../upcloud-csi/README.md) chart needs the same
UpCloud API credentials. The cleanest pattern is:

1. Install `upcloud-ccm` first with `credentials.create=true`. It creates a
   Secret named `<release>-credentials`.
2. Install `upcloud-csi` with
   `credentials.existingSecret=<release>-credentials`.

Sharing is convenient but gives both drivers one identity. Separate
sub-accounts (load balancers and servers for the CCM, storage for the CSI
driver) limit what a leaked credential can do.

## Uninstall

```bash
helm uninstall upcloud-ccm -n kube-system
```

Existing LoadBalancer Services will retain their UpCloud Managed Load
Balancers until the Service objects themselves are deleted.

## Upgrading

```bash
helm upgrade upcloud-ccm ./charts/upcloud-ccm -n kube-system \
  -f my-values.yaml
```

Leader election + rolling update strategy (`maxUnavailable: 0`) keeps at
least one CCM replica serving throughout the upgrade.

See [CHANGELOG.md](CHANGELOG.md) for version-specific upgrade notes; 0.5.0
changes the default image and the credential variables.

## Configuration reference

A full table of values is below (kept in sync with `values.yaml` by
`helm-docs`).

<!-- helm-docs-values-table-start -->
See [`values.yaml`](values.yaml) for the full list of values. Key knobs:

| Key | Default | Description |
|---|---|---|
| `replicaCount` | `2` | Number of CCM replicas. |
| `ccmConfig.clusterID` | `""` (REQUIRED) | Stable cluster identifier. |
| `ccmConfig.clusterName` | `"my-k3s-cluster"` | Name surfaced in UpCloud Hub. |
| `ccmConfig.loadBalancerPlan` | `"development"` | Default plan for managed LBs. |
| `credentials.create` | `true` | Create a Secret from `token`, or `username`/`password`. |
| `credentials.token` | `""` | UpCloud API token; username and password are optional when set. |
| `credentials.existingSecret` | `""` | Reference an externally-managed Secret (`tokenKey`, `usernameKey`, `passwordKey`, each optional). |
| `serviceAccount.create` | `true` | Set `false` if your cluster pre-creates the CCM SA. |
| `rbac.create` | `true` | Renders ClusterRole + ClusterRoleBinding. Set `false` if your cluster ships CCM RBAC. |
| `images.ccm.registry` | `ghcr.io` | Overridden by `global.imageRegistry`. |
| `images.ccm.repository` | `ankraio/images/upcloud-cloud-controller-manager` | Ankra's patched build; `upcloudltd/cloud-controller-manager` for stock. |
| `images.ccm.tag` | `"v1.2.3-ankra.6"` | Used when `digest` is empty; empty falls back to `.Chart.AppVersion`. |
| `images.ccm.digest` | `sha256:f2cc871e...` | Multi-arch index of `v1.2.3-ankra.6`; takes precedence over `tag`. |
| `metrics.serviceMonitor.enabled` | `false` | Opt-in Prometheus Operator integration. |
| `metrics.podMonitor.enabled` | `false` | Direct pod scraping (alternative to ServiceMonitor). |
| `metrics.prometheusRule.enabled` | `false` | Render recommended alert rules. |
| `metrics.authDelegation.enabled` | `true` | Bind the CCM to `system:auth-delegator` and the authentication reader (with `rbac.create` and `metrics.enabled`). |
| `metrics.reader.create` | `true` | Render a `/metrics`-only scrape identity and token for enabled monitors. |
| `dashboard.enabled` | `false` | Grafana dashboard ConfigMap (sidecar discovery). |
| `tests.enabled` | `true` | Render the `helm test` rollout-status pod. |
| `networkPolicy.enabled` | `false` | Opt-in NetworkPolicy. |
| `podDisruptionBudget.enabled` | `true` | Active when `replicaCount > 1`. |
| `hostAliases` / `dnsConfig` / `runtimeClassName` / `schedulerName` | `[]` / `{}` / `""` / `""` | Pod-spec passthroughs. |
| `fsGroupChangePolicy` | `OnRootMismatch` | Skip fsGroup chowns when already correct. |
| `terminationMessagePolicy` | `FallbackToLogsOnError` | Surface logs on non-zero exits. |
<!-- helm-docs-values-table-end -->

## See also

- [upcloud-csi](../upcloud-csi/README.md) - block-storage CSI driver, installs alongside the CCM.
- UpCloud documentation: [Getting started with Kubernetes on UpCloud](https://upcloud.com/community/tutorials/getting-started-upcloud-kubernetes-services).
