# charts

In-tree Helm charts maintained by the Ankra platform team.

| Chart | Description | Source of truth |
|---|---|---|
| [`upcloud-ccm`](upcloud-ccm/README.md) | UpCloud Cloud Controller Manager — provisions LoadBalancers, manages node labels, clears the `uninitialized` cloud-provider taint. | Hand-written from UpCloud docs; image `ghcr.io/upcloudltd/cloud-controller-manager`. |
| [`upcloud-csi`](upcloud-csi/README.md) | UpCloud CSI block-storage driver — controller Deployment, snapshot-controller, node DaemonSet, three StorageClasses. | Vendored from upstream [`UpCloudLtd/upcloud-csi`](https://github.com/UpCloudLtd/upcloud-csi); auto-bumped daily. |
| [`ankra-cloud-ccm`](ankra-cloud-ccm/README.md) | Ankra Cloud Cloud Controller Manager (provider `ankracloud`) - initialises nodes, provisions Ankra load balancers for Services of type LoadBalancer, clears the `uninitialized` cloud-provider taint. Multi-arch image on `share.ankra.cloud`. | Ankra-maintained in [`ankraio/ankra-cloud-ccm`](https://github.com/ankraio/ankra-cloud-ccm) (`charts/ankra-cloud-ccm`); copied here for each release. |
| [`cloudflare-operator`](cloudflare-operator/README.md) | Cloudflare Tunnel operator (Tunnel / ClusterTunnel / TunnelBinding / AccessTunnel CRDs) — plus optional `ClusterOriginIssuer` for the cert-manager Origin CA external issuer. | Vendored from upstream [`adyanth/cloudflare-operator`](https://github.com/adyanth/cloudflare-operator); auto-bumped daily. |
| [`digitalocean-ccm`](digitalocean-ccm/README.md) | DigitalOcean Cloud Controller Manager - provisions DO Load Balancers, manages node lifecycle, clears the `uninitialized` cloud-provider taint. | Vendored from upstream [`digitalocean/digitalocean-cloud-controller-manager`](https://github.com/digitalocean/digitalocean-cloud-controller-manager) release manifests (no upstream chart exists); auto-bumped daily. |
| [`digitalocean-csi`](digitalocean-csi/README.md) | DigitalOcean CSI block-storage driver - controller StatefulSet, node DaemonSet, snapshot-controller, snapshot CRDs, four `do-block-storage*` StorageClasses. | Vendored from upstream [`digitalocean/csi-digitalocean`](https://github.com/digitalocean/csi-digitalocean) release manifests (no upstream chart exists); auto-bumped daily. |
| [`hermes-agent`](hermes-agent/README.md) | Nous Research [Hermes Agent](https://github.com/NousResearch/hermes-agent) - LLM agent gateway with an optional OpenAI-compatible API server. Digest-pinned, non-root, egress-restricted by default, with render-time hardening guardrails. | Ankra-maintained; image `docker.io/nousresearch/hermes-agent`, digest re-pinned daily. |
| [`claude-code-openai-wrapper`](claude-code-openai-wrapper/README.md) | [Claude Code OpenAI API Wrapper](https://github.com/RichardAtCT/claude-code-openai-wrapper) - OpenAI-compatible `/v1/chat/completions` endpoint backed by the Claude Agent SDK. Digest-pinned, non-root, egress-restricted by default, with render-time hardening guardrails. | Ankra-maintained; upstream publishes no image, so the image is built in-repo ([`images/claude-code-openai-wrapper/`](images/claude-code-openai-wrapper/)) from the pinned upstream release. |
| [`psono`](psono/README.md) | Self-hosted [Psono](https://psono.com/) password manager — server, web client and optional admin client behind a single Ingress (Traefik by default). Bring your own PostgreSQL + Secrets. | Hand-written from Psono [server install docs](https://doc.psono.com/admin/installation/install-server-ce.html); images `psono/psono-{server,client,admin-client}`. |
| [`isms-builder`](isms-builder/README.md) | [ISMS Builder](https://github.com/coolstartnow/isms-builder) - open-source ISO 27001 / NIS2 ISMS template builder. Digest-pinned, non-root (restricted-profile), persistent data volume, same-namespace-only NetworkPolicy, with render-time hardening guardrails. | Ankra-maintained; upstream image `ghcr.io/coolstartnow/isms-builder`, digest re-pinned via `scripts/sync-image-digest.sh`. |
| [`ankra-cloud-csi`](ankra-cloud-csi/README.md) | Ankra Cloud CSI block-storage driver `csi.ankra.cloud` - controller Deployment, node DaemonSet, five StorageClasses (zone-aware `ankra-default` default), snapshots, online expansion, per-node storage capacity for the scheduler. Multi-arch image on `share.ankra.cloud`. | Ankra-maintained in [`ankraio/ankra-cloud-csi`](https://github.com/ankraio/ankra-cloud-csi) (`charts/ankra-cloud-csi`); copied here for each release. |
| [`ankra-cloud-cosi`](ankra-cloud-cosi/README.md) | Ankra Cloud COSI driver `cosi.ankra.cloud` (preview) - S3 buckets on Ankra Cloud object storage from `BucketClaim`s, and a Secret with the endpoint and key from `BucketAccess`es. One Deployment with the upstream provisioner sidecar. Needs `cosi-controller` installed first. Multi-arch image on `share.ankra.cloud`. | Ankra-maintained in [`ankraio/ankra-cloud-csi`](https://github.com/ankraio/ankra-cloud-csi) (`charts/ankra-cloud-cosi`); copied here for each release. |
| [`gateway-api-crds`](gateway-api-crds/README.md) | Kubernetes Gateway API CRDs, standard channel, plus upstream's safe-upgrades admission policy. Kept on uninstall. The chart version is the Gateway API release. | Vendored from upstream [`kubernetes-sigs/gateway-api`](https://github.com/kubernetes-sigs/gateway-api) by `scripts/sync-gateway-api-crds.sh` |
| [`cosi-controller`](cosi-controller/README.md) | The Kubernetes [COSI](https://github.com/kubernetes-sigs/container-object-storage-interface) controller and its CRDs (BucketClass, BucketClaim, Bucket, BucketAccessClass, BucketAccess; `objectstorage.k8s.io/v1alpha1`), which a COSI driver such as `ankra-cloud-cosi` needs first. CRDs kept on uninstall; controller hardened and pinned by digest. The chart version is the COSI release. | Vendored from upstream [`kubernetes-sigs/container-object-storage-interface`](https://github.com/kubernetes-sigs/container-object-storage-interface) at a release tag by `scripts/sync-cosi-controller.sh <tag>`; bumped by hand, together with `ankra-cloud-cosi`'s sidecar. |
| [`kamaji`](kamaji/README.md) | [Kamaji](https://github.com/clastix/kamaji) hosted control plane manager - runs tenant Kubernetes control planes as pods (TenantControlPlane, DataStore and KubeconfigGenerator CRDs). Needs cert-manager. The `kamaji-etcd` subchart is removed, so it deploys no datastore and sets no default one; telemetry is off. | Vendored from upstream [`clastix/kamaji`](https://github.com/clastix/kamaji) (`charts/kamaji`, Apache-2.0) at an edge tag by `scripts/sync-kamaji.sh <tag>`; bumped by hand, image pinned to the tag. The chart version is the tag without `-edge`. |

## Install via `helm repo add` (recommended)

Charts are published as a classic HTTP Helm repository on GitHub Pages and
indexed on [ArtifactHub](https://artifacthub.io/packages/search?repo=ankra-charts).

```bash
helm repo add ankra https://ankraio.github.io/ankra-charts
helm repo update
helm search repo ankra

# UpCloud CCM
helm install upcloud-ccm ankra/upcloud-ccm --version 0.5.1 -n kube-system \
  --set ccmConfig.clusterID="$(uuidgen)" \
  --set credentials.username="$UPCLOUD_USERNAME" \
  --set credentials.password="$UPCLOUD_PASSWORD"

# UpCloud CSI
helm install upcloud-csi ankra/upcloud-csi --version 0.7.0 -n kube-system \
  --set storageClasses.defaultClass=maxiops

# Ankra Cloud CCM - kubelets must run with --cloud-provider=external.
kubectl -n kube-system create secret generic ankra-cloud-ccm --from-literal=token="$ANKRA_CLOUD_TOKEN"
helm install ankra-cloud-ccm ankra/ankra-cloud-ccm --version 0.1.2 -n kube-system \
  --set api.existingSecret=ankra-cloud-ccm --set clusterName=production

# Cloudflare operator
helm install cloudflare-operator ankra/cloudflare-operator --version 0.3.0 \
  -n cloudflare-operator-system --create-namespace \
  -f cloudflare-operator/values-examples/minimal.yaml

# DigitalOcean CCM
helm install digitalocean-ccm ankra/digitalocean-ccm --version 0.2.0 -n kube-system \
  --set credentials.token="$DIGITALOCEAN_ACCESS_TOKEN"

# DigitalOcean CSI
helm install digitalocean-csi ankra/digitalocean-csi --version 0.2.0 -n kube-system \
  --set credentials.create=false \
  --set credentials.existingSecret=digitalocean

# Hermes Agent - the API keys have to come from a Secret you already manage.
kubectl -n hermes create secret generic hermes-credentials \
  --from-literal=OPENROUTER_API_KEY="$OPENROUTER_API_KEY"
helm install hermes ankra/hermes-agent --version 0.5.0 -n hermes --create-namespace \
  --set secrets.existingSecret=hermes-credentials

# Ankra Cloud CSI - the API token from a Secret you manage.
kubectl -n kube-system create secret generic ankra-cloud-csi-api --from-literal=token="$ANKRA_CLOUD_TOKEN"
helm install ankra-cloud-csi ankra/ankra-cloud-csi --version 0.4.0 -n kube-system \
  --set api.existingSecret=ankra-cloud-csi-api

# COSI controller and CRDs - once per cluster, before any COSI driver. Uninstall keeps the CRDs.
helm install cosi-controller ankra/cosi-controller --version 0.2.2 \
  -n container-object-storage-system --create-namespace

# Ankra Cloud COSI (object storage buckets) - after cosi-controller.
helm install ankra-cloud-cosi ankra/ankra-cloud-cosi --version 0.3.1 -n kube-system \
  --set api.existingSecret=ankra-cloud-csi-api --set bucketClass.zone=<zone>

# Kamaji (hosted control planes) - needs cert-manager. The CRDs' conversion
# webhook names kamaji-webhook-service in kamaji-system, so keep that release
# name and namespace.
helm install kamaji ankra/kamaji --version 26.11.5 -n kamaji-system --create-namespace
```

## Install from GHCR (OCI)

Charts are also published to GitHub Container Registry on every merge to `main`
that touches a chart (or manually via **Actions → charts-publish → Run workflow**).

Registry namespace: `oci://ghcr.io/ankraio/ankra-charts`

```bash
# UpCloud CCM (0.2.0+ ships PrometheusRule, PodMonitor, Grafana dashboard, helm test hook)
helm install upcloud-ccm oci://ghcr.io/ankraio/ankra-charts/upcloud-ccm \
  --version 0.5.0 -n kube-system \
  --set ccmConfig.clusterID="$(uuidgen)" \
  --set credentials.username="$UPCLOUD_USERNAME" \
  --set credentials.password="$UPCLOUD_PASSWORD"

# UpCloud CSI (0.2.0+ ships VolumeSnapshotClass with Retain policy, periodic snapshot CronJob,
# allowedTopologies, PrometheusRule, PodMonitor, Grafana dashboard, helm test hook)
helm install upcloud-csi oci://ghcr.io/ankraio/ankra-charts/upcloud-csi \
  --version 0.6.0 -n kube-system \
  --set storageClasses.defaultClass=maxiops

# Ankra Cloud CCM (also at oci://share.ankra.cloud/charts/ankra-cloud-ccm)
helm install ankra-cloud-ccm oci://ghcr.io/ankraio/ankra-charts/ankra-cloud-ccm \
  --version 0.1.2 -n kube-system \
  --set api.existingSecret=ankra-cloud-ccm --set clusterName=production

# Cloudflare operator
helm install cloudflare-operator oci://ghcr.io/ankraio/ankra-charts/cloudflare-operator \
  --version 0.3.0 -n cloudflare-operator-system --create-namespace \
  -f cloudflare-operator/values-examples/minimal.yaml

# DigitalOcean CCM + CSI (share the conventional `digitalocean` Secret)
helm install digitalocean-ccm oci://ghcr.io/ankraio/ankra-charts/digitalocean-ccm \
  --version 0.2.0 -n kube-system \
  --set credentials.token="$DIGITALOCEAN_ACCESS_TOKEN"

helm install digitalocean-csi oci://ghcr.io/ankraio/ankra-charts/digitalocean-csi \
  --version 0.2.0 -n kube-system \
  --set credentials.create=false \
  --set credentials.existingSecret=digitalocean-ccm-credentials

# Hermes Agent (LLM agent gateway) — see hermes-agent/README.md for the
# Secret it expects and the guardrails it enforces.
helm install hermes oci://ghcr.io/ankraio/ankra-charts/hermes-agent \
  --version 0.5.0 -n hermes --create-namespace \
  --set secrets.existingSecret=hermes-credentials

# Ankra Cloud CSI (also at oci://share.ankra.cloud/charts/ankra-cloud-csi)
helm install ankra-cloud-csi oci://ghcr.io/ankraio/ankra-charts/ankra-cloud-csi \
  --version 0.4.0 -n kube-system \
  --set api.existingSecret=ankra-cloud-csi-api

# Gateway API CRDs (standard channel), kept on uninstall
helm install gateway-api-crds oci://ghcr.io/ankraio/ankra-charts/gateway-api-crds \
  --version 1.7.0 -n gateway-system --create-namespace

# COSI controller and CRDs (objectstorage.k8s.io/v1alpha1), CRDs kept on uninstall
helm install cosi-controller oci://ghcr.io/ankraio/ankra-charts/cosi-controller \
  --version 0.2.2 -n container-object-storage-system --create-namespace

# Psono (self-hosted password manager) — requires the BYO Secrets described
# in psono/README.md to already exist in the target namespace.
helm install psono oci://ghcr.io/ankraio/ankra-charts/psono \
  --version 2.0.0 -n psono --create-namespace \
  --set base_url=https://psono.example.com \
  --set domain=example.com \
  --set ingress.enabled=true \
  --set ingress.tls.enabled=true
```

### UpCloud - observability overlays

```bash
# Full kube-prometheus-stack integration for both charts (alerts + dashboard).
helm upgrade upcloud-ccm oci://ghcr.io/ankraio/ankra-charts/upcloud-ccm \
  --version 0.5.0 -n kube-system \
  -f upcloud-ccm/values-examples/observability.yaml \
  --set ccmConfig.clusterID="$(uuidgen)" \
  --set credentials.username="$UPCLOUD_USERNAME" \
  --set credentials.password="$UPCLOUD_PASSWORD"

helm upgrade upcloud-csi oci://ghcr.io/ankraio/ankra-charts/upcloud-csi \
  --version 0.6.0 -n kube-system \
  -f upcloud-csi/values-examples/observability.yaml

# Periodic VolumeSnapshot CronJob (daily 02:00 UTC, 7-snapshot retention).
helm upgrade upcloud-csi oci://ghcr.io/ankraio/ankra-charts/upcloud-csi \
  --version 0.6.0 -n kube-system \
  -f upcloud-csi/values-examples/backup-cronjob.yaml

# Multi-zone topology constraints.
helm upgrade upcloud-csi oci://ghcr.io/ankraio/ankra-charts/upcloud-csi \
  --version 0.6.0 -n kube-system \
  -f upcloud-csi/values-examples/multi-zone.yaml
```

Private clusters need a registry login first:

```bash
helm registry login ghcr.io -u <github-user> -p <github-pat-with-read:packages>
```

## Verifying a published chart

Charts are signed with [cosign](https://docs.sigstore.dev/) using keyless
GitHub OIDC - there is no long-lived signing key to steal. The certificate
identity is the exact workflow file that published the chart, on `main`, so
verify against that identity rather than a pattern: a pattern such as
`^https://github\.com/ankraio/ankra-charts/` would also accept a signature
made by any other workflow, on any branch, in this repository.

| Channel | Signed by (`--certificate-identity`) |
|---|---|
| GHCR (`oci://ghcr.io/ankraio/ankra-charts/<chart>`) | `https://github.com/ankraio/ankra-charts/.github/workflows/charts-publish.yml@refs/heads/main` |
| GitHub Pages (`helm repo add ankra https://ankraio.github.io/ankra-charts`) | `https://github.com/ankraio/ankra-charts/.github/workflows/charts-pages.yml@refs/heads/main` |

The issuer is always `https://token.actions.githubusercontent.com`. The commands
below work with cosign v2 and v3.

Charts pushed to GHCR also carry an SPDX SBOM attestation (versions pushed
before 2026-08-17 have neither signature nor attestation there). cosign takes
the registry reference without the `oci://` prefix Helm uses:

```bash
cosign verify ghcr.io/ankraio/ankra-charts/<chart>:<version> \
  --certificate-identity https://github.com/ankraio/ankra-charts/.github/workflows/charts-publish.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com

cosign verify-attestation --type spdxjson \
  ghcr.io/ankraio/ankra-charts/<chart>:<version> \
  --certificate-identity https://github.com/ankraio/ankra-charts/.github/workflows/charts-publish.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

The GitHub Pages repo publishes a cosign bundle beside every package, so
`helm repo add` consumers can verify the same way. A published version is never
re-packaged or re-signed, so a package and its bundle stay byte-identical for
as long as they are listed.

```bash
curl -fsSLO https://ankraio.github.io/ankra-charts/<chart>-<version>.tgz
curl -fsSLO https://ankraio.github.io/ankra-charts/<chart>-<version>.tgz.cosign.bundle
cosign verify-blob <chart>-<version>.tgz \
  --bundle <chart>-<version>.tgz.cosign.bundle \
  --certificate-identity https://github.com/ankraio/ankra-charts/.github/workflows/charts-pages.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Install from source (local checkout)

1. **`upcloud-ccm`** first (on UpCloud-backed clusters) - it creates the
   shared `<release>-credentials` Secret used by both UpCloud charts.
2. **`upcloud-csi`** second - defaults to reusing the CCM-created Secret.
3. **`cloudflare-operator`** independently - requires only cert-manager and
   a `cloudflare-secrets` Secret in the install namespace.

```bash
# 1. UpCloud CCM
helm install upcloud-ccm ./upcloud-ccm -n kube-system \
  --set ccmConfig.clusterID="$(uuidgen)" \
  --set credentials.username="$UPCLOUD_USERNAME" \
  --set credentials.password="$UPCLOUD_PASSWORD"

# 2. UpCloud CSI (reuses the CCM Secret by default)
helm install upcloud-csi ./upcloud-csi -n kube-system \
  --set storageClasses.defaultClass=maxiops

# 3. Cloudflare operator (assumes cert-manager + cloudflare-secrets exist)
helm install cloudflare-operator ./cloudflare-operator \
  -n cloudflare-operator-system --create-namespace \
  -f ./cloudflare-operator/values-examples/minimal.yaml

# 4. Psono — independent of the above, assumes a PostgreSQL + psono-secret
#    / psono-database-secret Secret already exist in the namespace.
helm install psono ./psono -n psono --create-namespace \
  --set base_url=https://psono.example.com \
  --set domain=example.com \
  --set ingress.enabled=true \
  --set ingress.tls.enabled=true
```

## Automation

### Ankra Pipelines

CI runs on [Ankra Pipelines](https://docs.ankra.io) from [`.ankra/pipeline.yaml`](.ankra/pipeline.yaml); the stages call the scripts under [`ci/`](ci/). Results land on every pull request as one `Ankra pipeline` check.

| Stage | Trigger | What it does |
|---|---|---|
| `tools` | every run | Installs the pinned toolchain (helm, helm-unittest, kubeconform, yq, jq, shellcheck, gitleaks, trivy, crane, and the envtest kube-apiserver/etcd builds) into the workspace, each checked against its sha256/sha512 ([`ci/tools.sh`](ci/tools.sh)). |
| `shellcheck` | PR / push to `main` touching `scripts/`, `ci/`, `Makefile` | `shellcheck scripts/*.sh ci/*.sh`, then the tests of the CI scripts (`ci/*-test.sh`). |
| `secret-scan` | every PR / push to `main` (weekly as `secret-scan-weekly`) | Full-history [`gitleaks`](https://github.com/gitleaks/gitleaks) scan. Config: [`.gitleaks.toml`](.gitleaks.toml); false positives: [`.gitleaksignore`](.gitleaksignore). |
| `charts` | every PR / push to `main` | `make test` (lint, template, unittest) over every chart, including those with no gate of their own, and [`ci/image-annotations-check.sh`](ci/image-annotations-check.sh): each `artifacthub.io/images` annotation lists exactly the images the chart renders by default. |
| `gate-<chart>` | PR / push touching that chart, `scripts/`, `ci/` or `Makefile` | [`ci/chart-gate.sh`](ci/chart-gate.sh): `helm lint`, `helm template` of every overlay, `kubeconform`, `helm-unittest`; for hermes-agent, isms-builder and claude-code-openai-wrapper also the guardrails that weak configurations are refused for the right reason, `trivy config` (fails on HIGH/CRITICAL) and the check that the pinned image digest still resolves; for gateway-api-crds the upstream-match and CRD-annotation checks; for kamaji the upstream-match check (`scripts/sync-kamaji.sh` at the appVersion tag gives no diff), the pinned image on every Deployment, no `kamaji-etcd` dependency, no default datastore and telemetry off; for cosi-controller the upstream-match check (`scripts/sync-cosi-controller.sh` at the appVersion tag gives no diff, so the pinned digest still resolves), every CRD kept on uninstall and serving `objectstorage.k8s.io/v1alpha1`, and `ankra-cloud-cosi`'s sidecar at the same COSI release (also checked by `gate-ankra-cloud`). |
| `dry-run` × 1.27 / 1.29 / 1.31 / 1.34 / 1.35 / 1.36 | PR / push touching any chart it installs | [`ci/dry-run.sh`](ci/dry-run.sh): `helm install --dry-run=server` against a real kube-apiserver per minor, the upcloud charts and the kamaji CRDs (server-side apply, all Established) on 1.34-1.36 and the others on 1.27-1.31 (envtest builds started as processes; a pipeline step cannot run kind), plus a real install of gateway-api-crds on 1.31 that checks the release Secret stays under the 1 MiB limit and that uninstall keeps the CRDs, and on every minor a real install of cosi-controller with `ankra-cloud-cosi` dry-run against the CRDs it serves (its classes rendered and accepted) and an uninstall that keeps the CRDs. |
| `sync-upcloud`, `sync-digitalocean`, `sync-cloudflare-operator`, `sync-hermes-agent` | daily schedule (`task=sync`) | [`ci/sync.sh`](ci/sync.sh): runs `scripts/sync-upstream.sh` / `scripts/sync-image-digest.sh`, lints the result and opens or updates a rolling PR (`chore/charts-<family>-sync`), labelled `needs-review` on a structural change and `security` when a pinned tag moved. A manual run on any branch but `main` is a dry run. |
| `artifacthub-verify` | hourly schedule (`task=artifacthub-verify`) | Checks that the Helm repo is registered on Artifact Hub and that every version in the published `index.yaml` is listed there. |

Scheduled runs are rows created with `ankra pipeline schedules create --repository <id> --cron <cron> --input task=<task>`; `on.schedule` in the pipeline documents them. A manual run takes the same `task` input: `ankra pipeline run --repository <id> --input task=sync`.

### GitHub Actions

Publishing stays on GitHub Actions because it signs with keyless cosign tied to GitHub's OIDC identity, which is what [Verifying a published chart](#verifying-a-published-chart) tells you to check. The kind smoke tests that start containers stay there too.

| Workflow | Trigger | What it does |
|---|---|---|
| [`charts-smoke.yml`](.github/workflows/charts-smoke.yml) | PR / push to `main` under `hermes-agent/**`, `isms-builder/**`, `claude-code-openai-wrapper/**`, `cloudflare-operator/**` | A **real** `helm install --wait` on kind of each changed chart: hermes-agent (process must not run as root), isms-builder and claude-code-openai-wrapper under the PodSecurity `restricted` profile with their API probed through the Service, and `ct install` of cloudflare-operator with cert-manager across K8s 1.27 / 1.29 / 1.31. |
| [`charts-claude-wrapper-image.yml`](.github/workflows/charts-claude-wrapper-image.yml) | Push to `main` under `images/claude-code-openai-wrapper/**` + `workflow_dispatch` | Builds `ghcr.io/ankraio/images/claude-code-openai-wrapper` (amd64 + arm64) from the upstream commit pinned in the Dockerfile and cosign-signs it. The chart keeps pulling its pinned digest until `sync-image-digest.sh` re-pins it in a reviewed chart release. |
| `build-checkov-image`, `scan-checkov-image`, `distribute-checkov-image` ([`.ankra/pipeline.yaml`](.ankra/pipeline.yaml)) | Changes under `images/checkov/**` | Builds `share.ankra.cloud/library/checkov:<upstream>-ankra.N`, a hardened rebuild of `bridgecrew/checkov` with openssh-client (CISA KEV CVE-2026-123158) removed, which anyone can pull. See [`images/checkov/README.md`](images/checkov/README.md). |
| [`charts-trivy-image.yml`](.github/workflows/charts-trivy-image.yml) | PR / push to `main` under `images/trivy/**` + `workflow_dispatch` | Builds `ghcr.io/ankraio/images/trivy:<upstream>-ankra.N` (amd64 + arm64): the digest-pinned upstream `aquasec/trivy` image with `brotli-libs` raised to the Alpine release that fixes the known-exploited CVE-2026-111497, until an upstream Trivy release carries it. A PR builds it and has it scan itself (fails on a fixable CRITICAL OS package); a push to `main` publishes and cosign-signs it, refusing to overwrite an existing tag. The Ankra security-baseline profile pins it by digest. |
| [`charts-publish.yml`](.github/workflows/charts-publish.yml) | Push to `main` (chart paths), every 6 hours + `workflow_dispatch` | Publishes every `Chart.yaml` version GHCR does not have yet ([`scripts/unpublished-charts.sh`](scripts/unpublished-charts.sh)) to `oci://ghcr.io/ankraio/ankra-charts/<chart>:<version>`, signs it with cosign (keyless) and attaches an SPDX SBOM attestation, then checks that the current version of every chart is published, signed and attested. A published version is never pushed again. The schedule picks up a release whose push event GitHub dropped. |
| [`charts-pages.yml`](.github/workflows/charts-pages.yml) | Push to `main` (chart paths), every 6 hours + `workflow_dispatch` | Package, sign and add to `index.yaml` on the `gh-pages` branch only the chart versions not published there yet (the `helm repo add` HTTP repo; auto-tracked by ArtifactHub). A released `.tgz`, its cosign bundle and its index entry are never rewritten; the job fails if an existing entry's digest would change, and warns when a chart's source changed without a version bump. With nothing new to publish, it checks that the site serves the whole index and asks for a GitHub Pages build when it does not. |

## Publishing to Artifact Hub

Publishing is pull-based. Artifact Hub is pointed at the GitHub Pages Helm repo
**once**, and from then on it re-reads `index.yaml` roughly every 30 minutes and
lists every new chart version by itself. `charts-pages` adds every new chart
version to that `index.yaml`, so once the repository is registered there is
no per-chart and no per-release step: bump `version:` in a chart's `Chart.yaml`,
merge to `main`, and the new version appears on Artifact Hub on its own.

A new top-level chart directory is discovered automatically by
`scripts/discover-charts.sh` and needs no Artifact Hub UI step of its own.

### Registration (already done)

The single Artifact Hub repository entry covers every chart and **is already
registered** — there is nothing to do for a new chart or a new release:

| | |
|---|---|
| Organization | `ankra` |
| Name | `ankra-charts` |
| URL | `https://ankraio.github.io/ankra-charts` |
| Repository ID | `960356cc-6378-4f2d-a55f-429fbab4cc92` |

That ID is recorded in [`.github/artifacthub-repo.yml`](.github/artifacthub-repo.yml)
and served from `gh-pages` at
[`/artifacthub-repo.yml`](https://ankraio.github.io/ankra-charts/artifacthub-repo.yml),
which is what Artifact Hub reads to grant the Verified Publisher label. Keep it —
dropping it downgrades the listing.

The `ARTIFACTHUB_API_KEY_ID` / `ARTIFACTHUB_API_KEY_SECRET` secrets remain
**optional**. They only let `charts-pages` manage the repository entry over the
API (re-register it if deleted, re-claim ownership); publishing does not need
them. To set them up, create an authorization key under
[Artifact Hub → Control Panel → Authorization keys](https://artifacthub.io/control-panel/authorization-keys)
as a member of the `ankra` organization, then:

```bash
gh secret set ARTIFACTHUB_API_KEY_ID -R ankraio/ankra-charts
gh secret set ARTIFACTHUB_API_KEY_SECRET -R ankraio/ankra-charts
```

If the entry is ever deleted, re-add it at Artifact Hub → Control Panel →
Repositories → Add with the values in the table above. Until it exists, charts
still publish to the Pages Helm repo and to GHCR but are **not listed on
Artifact Hub**, and `charts-pages` says so in its job summary rather than
passing silently.

### Verification

Artifact Hub drops a version it dislikes (a malformed annotation is enough)
without failing anything on the publishing side, and then refuses to reprocess
it until the `index.yaml` digest changes — so a chart can stay unlisted
indefinitely while every workflow here is green.
The `artifacthub-verify` stage of [`.ankra/pipeline.yaml`](.ankra/pipeline.yaml)
closes that loop: hourly, it checks that the
repository is registered and that every version in the published `index.yaml` is
actually live on Artifact Hub, failing loudly when one is missing. It needs no
credentials and can be run locally:

```bash
bash scripts/artifacthub-verify.sh
```

The sync script (`scripts/sync-upstream.sh`) is idempotent - re-running it
with the same upstream version produces zero git diff. Exit codes:

| Code | Meaning |
|---|---|
| 0 | Success - tag-only diff (safe to auto-merge). |
| 1 | Error. |
| 2 | Success - structural change in vendored YAML; needs human review. |

## Local development

```bash
# Quick status - what versions are upstream vs vendored?
./scripts/sync-upstream.sh check

# Render charts.
helm template ccm ./upcloud-ccm -n kube-system \
  --set ccmConfig.clusterID=ci-test \
  --set credentials.username=u --set credentials.password=p
helm template csi ./upcloud-csi -n kube-system
helm template cf ./cloudflare-operator -n cloudflare-operator-system
helm template psono ./psono -n psono \
  --set base_url=https://psono.example.com --set domain=example.com

# Run helm-unittest suites.
helm plugin install https://github.com/helm-unittest/helm-unittest --version v0.5.2
helm unittest upcloud-ccm
helm unittest upcloud-csi
helm unittest cloudflare-operator
helm unittest digitalocean-ccm
helm unittest digitalocean-csi
helm unittest psono
helm unittest hermes-agent

# Sync a chart to a specific upstream version.
./scripts/sync-upstream.sh csi v1.5.0
./scripts/sync-upstream.sh ccm v1.2.3
./scripts/sync-upstream.sh cloudflare v0.13.1
./scripts/sync-upstream.sh do-ccm v0.1.67
./scripts/sync-upstream.sh do-csi v4.17.0

# Re-vendor kamaji at another upstream edge tag (no scheduled sync; bumped by hand).
./scripts/sync-kamaji.sh 26.11.4-edge

# Re-vendor the COSI controller and CRDs at an upstream release tag (bumped by hand,
# together with ankra-cloud-cosi's objectstorage-sidecar).
./scripts/sync-cosi-controller.sh v0.2.2

# Re-pin the hermes-agent image digest (check | <tag> | latest).
./scripts/sync-image-digest.sh hermes-agent check
./scripts/sync-image-digest.sh hermes-agent latest

# Or simply `make test` from this repo root.
make test

# Scan for committed secrets (needs gitleaks: https://github.com/gitleaks/gitleaks).
make secret-scan
```

## Layout

```
ankra-charts/                        (this repo root)
├── README.md
├── Makefile
├── .github/workflows/               (GitHub Actions - must live here)
├── scripts/sync-upstream.sh
├── scripts/sync-image-digest.sh
├── hermes-agent/                    (hand-written, image digest synced daily)
├── upcloud-ccm/
├── upcloud-csi/
├── cloudflare-operator/
├── digitalocean-ccm/
├── digitalocean-csi/
├── gateway-api-crds/                (vendored by scripts/sync-gateway-api-crds.sh)
├── kamaji/                          (vendored by scripts/sync-kamaji.sh, bumped by hand)
├── cosi-controller/                 (vendored by scripts/sync-cosi-controller.sh, bumped by hand)
└── psono/                           (hand-written, no upstream sync)
```

## License

Apache-2.0, matching the upstream projects.
