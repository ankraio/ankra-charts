# cosi-controller

The Kubernetes [Container Object Storage Interface](https://github.com/kubernetes-sigs/container-object-storage-interface)
(COSI) controller and its CRDs, as a Helm chart. The chart version is the COSI release it carries.

Kubernetes ships neither. A COSI driver such as [`ankra-cloud-cosi`](../ankra-cloud-cosi/README.md) needs both on the
cluster first: the CRDs it reads and writes, and the controller that binds every `BucketClaim` to a `Bucket` and hands
the `Bucket` and every `BucketAccess` to the driver their class names. Install this chart once per cluster, before the
driver.

## What it installs

| Object | Notes |
|---|---|
| `BucketClass`, `BucketClaim`, `Bucket`, `BucketAccessClass`, `BucketAccess` CRDs | API `objectstorage.k8s.io/v1alpha1`. Kept on uninstall |
| Deployment `container-object-storage-controller` | The controller, one replica (it elects a leader) |
| ServiceAccount, ClusterRole and ClusterRoleBinding, a Role and RoleBinding for the leader election Lease | Upstream's rules, unchanged |

Upstream publishes no Helm chart, only a kustomization. `scripts/sync-cosi-controller.sh` vendors from the release tag:

- the CRDs under `client/config/crd`, unchanged except for the annotations upstream's kustomization adds to them
  (`api-approved.kubernetes.io` among them: the apiserver refuses a CRD in a `*.k8s.io` group without it) and
  `helm.sh/resource-policy: keep`;
- the rules of the controller's ClusterRole and Role, unchanged (`templates/_upstream-rbac.tpl`);
- the controller image: upstream's kustomization at the tag names a staging build, so the chart runs the release build
  on `registry.k8s.io`, pinned by digest.

The Deployment is the chart's own: upstream's container and arguments, run non-root with a read-only root file system,
no capabilities, the `RuntimeDefault` seccomp profile, requests and a memory limit, and logging at verbosity 2 instead
of upstream's 5. The objects keep the names upstream's kustomization gives them.

## Which release

| Chart | COSI release | API | Matches |
|---|---|---|---|
| 0.2.2 | v0.2.2 | `objectstorage.k8s.io/v1alpha1` | `ankra-cloud-cosi` 0.3.x, whose `objectstorage-sidecar` is v0.2.2 |

A driver's sidecar and the controller have to speak the same COSI API. v0.2.2 is the latest COSI release; upstream's
main branch has moved on to `v1alpha2`, which no release carries yet.

## Install

```bash
helm repo add ankra https://ankraio.github.io/ankra-charts
helm repo update
helm install cosi-controller ankra/cosi-controller --version 0.2.2 \
  -n container-object-storage-system --create-namespace
```

or from GHCR:

```bash
helm install cosi-controller oci://ghcr.io/ankraio/ankra-charts/cosi-controller --version 0.2.2 \
  -n container-object-storage-system --create-namespace
```

Then the driver, for Ankra Cloud object storage [`ankra-cloud-cosi`](../ankra-cloud-cosi/README.md).

| Value | Default | What it sets |
| --- | --- | --- |
| `replicas` | `1` | Controller replicas. A second one only waits for the leader election Lease. |
| `verbosity` | `2` | klog verbosity. Upstream's manifest runs at 5. |
| `resources` | 10m CPU, 32Mi requested, 128Mi limit | The controller's requests and limits. |
| `nodeSelector`, `tolerations`, `affinity`, `priorityClassName` | tolerates control-plane nodes | Scheduling. |
| `image.repository` / `image.tag` / `image.digest` | the release build, by digest | Set by the sync script; clear `image.digest` to pull by tag. |

## Uninstalling keeps the CRDs

Every CRD carries `helm.sh/resource-policy: keep`. Deleting a CRD deletes every object of that kind, so `helm uninstall`
leaves them in place, along with every BucketClaim, Bucket and BucketAccess. Delete them by hand only if you mean to
remove those too.

## COSI already installed

An install fails closed when the CRDs or the controller's objects are already on the cluster without Helm ownership,
for example from `kubectl apply -k` of upstream's kustomization or of `deploy/cosi-controller` in
`ankraio/ankra-cloud-csi`. Helm reports the conflict and changes nothing. To move such a cluster to the chart, keep the
CRDs (they hold every bucket's record) and let Helm adopt them, and remove the old controller's own objects:

```bash
for crd in bucketclasses bucketclaims buckets bucketaccessclasses bucketaccesses; do
  kubectl label crd "${crd}.objectstorage.k8s.io" app.kubernetes.io/managed-by=Helm --overwrite
  kubectl annotate crd "${crd}.objectstorage.k8s.io" --overwrite \
    meta.helm.sh/release-name=cosi-controller meta.helm.sh/release-namespace=container-object-storage-system
done
kubectl -n container-object-storage-system delete deployment,serviceaccount,role,rolebinding \
  -l app.kubernetes.io/part-of=container-object-storage-interface
kubectl delete clusterrole,clusterrolebinding -l app.kubernetes.io/part-of=container-object-storage-interface
```

Then install the chart as above. BucketClaims and BucketAccesses wait while no controller runs and are picked up again
once it does.

## Updating to a new COSI release

```bash
./scripts/sync-cosi-controller.sh v0.2.3
```

It sets `version`, `appVersion`, the image and its digest, and the `artifacthub.io/images` annotation. Then update
`artifacthub.io/changes`, the table above, and run `helm unittest cosi-controller`. Move to a release only together with
a driver sidecar that speaks its API: the `gate-cosi-controller` stage fails when `ankra-cloud-cosi`'s
`objectstorage-sidecar` is at another release than this chart's controller. The script refuses an upstream controller
whose shape the chart's Deployment no longer matches (another container, arguments, environment, volumes, ports or
RBAC objects), a file that carries Helm template syntax, and an image tag it cannot resolve to a digest.
