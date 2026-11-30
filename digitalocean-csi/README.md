# digitalocean-csi

DigitalOcean CSI block-storage driver packaged as a Helm chart.

Upstream ships raw release manifests only (no Helm chart); this chart vendors
[`digitalocean/csi-digitalocean`](https://github.com/digitalocean/csi-digitalocean)
release manifests (`crds.yaml`, `driver.yaml`, `snapshot-controller.yaml`)
under `vendor/` and templates them with the conventions used across the
ankra-charts repository.

The chart ships:

- the controller StatefulSet (provisioner, attacher, snapshotter, resizer
  sidecars plus the DO plugin),
- the node DaemonSet (driver registrar + privileged plugin, with the
  automount-udev-rule deleter init container),
- the external snapshot-controller and the three
  `snapshot.storage.k8s.io` CRDs (under `crds/`, installed once by Helm),
- the four upstream `do-block-storage*` StorageClasses and the default
  VolumeSnapshotClass.

## Requirements

- Kubernetes >= 1.34 running on DigitalOcean Droplets (csi-provisioner v6
  needs the GA VolumeAttributesClass API).
- A DigitalOcean API token with read/write scope.

## Install

```bash
helm install digitalocean-csi oci://ghcr.io/ankraio/ankra-charts/digitalocean-csi \
  --version 0.2.0 -n kube-system \
  --set credentials.token="$DIGITALOCEAN_ACCESS_TOKEN"
```

Reusing an existing Secret (the upstream convention is a Secret named
`digitalocean` in `kube-system` with the token under the `access-token` key,
shared with the `digitalocean-ccm` chart):

```bash
helm install digitalocean-csi oci://ghcr.io/ankraio/ankra-charts/digitalocean-csi \
  --version 0.2.0 -n kube-system \
  --set credentials.create=false \
  --set credentials.existingSecret=digitalocean
```

## Key values

| Value | Default | Description |
|---|---|---|
| `credentials.create` | `true` | Render a Secret from `credentials.token`. |
| `credentials.existingSecret` | `""` | Use an externally-managed Secret instead. |
| `controller.nodeSelector` | `{}` | Exact-match pin. Prefer `controller.affinity` with control-plane label `Exists` for kubeadm+k3s. |
| `storageClasses.defaultClass` | `do-block-storage` | Which class carries the default-class annotation. |
| `snapshotController.enabled` | `true` | The snapshot-controller is a cluster singleton: disable it when the cluster already runs one (e.g. from upcloud-csi). |
| `node.kubeletDir` | `/var/lib/kubelet` | Kubelet data dir for non-standard distributions. |
| `images.<name>.digest` | pinned | Every default image is pinned by its multi-arch digest, which takes precedence over `tag`. Set `""` to fall back to the tag. |
| `controller.extraArgs` / `node.extraArgs` | `[]` | Extra DO plugin flags, e.g. `--attach-volume-directly=false`. |
| `controller.podSecurityContext` / `controller.securityContext` | non-root 65532, restricted | Applies to all five controller containers. |
| `node.pluginSecurityContext` | privileged, `SYS_ADMIN` | Required for formatting and mounting. |
| `node.registrarSecurityContext` | restricted (root) | node-driver-registrar. |
| `node.automountUdevDeleter.securityContext` | root, all capabilities dropped | udev-rule init container. |

See [values.yaml](values.yaml) for the full surface and
[values.schema.json](values.schema.json) for what is validated.

## Images (chart 0.2.0)

| Image | Version |
| -- | -- |
| `docker.io/digitalocean/do-csi-plugin` | v4.22.0 |
| `registry.k8s.io/sig-storage/csi-provisioner` | v6.3.0 |
| `registry.k8s.io/sig-storage/csi-attacher` | v4.13.0 |
| `registry.k8s.io/sig-storage/csi-snapshotter` | v8.6.0 |
| `registry.k8s.io/sig-storage/csi-resizer` | v2.2.1 |
| `registry.k8s.io/sig-storage/csi-node-driver-registrar` | v2.18.0 |
| `registry.k8s.io/sig-storage/snapshot-controller` | v8.6.0 |
| `docker.io/library/alpine` | 3.24.4 |

All are pinned by digest in `values.yaml`.

## Security posture

- Controller StatefulSet and snapshot-controller: non-root (65532), read-only
  root filesystem, no capabilities, no privilege escalation, `RuntimeDefault`
  seccomp.
- Node DaemonSet: the DO plugin is privileged (it mounts block devices); the
  registrar and the udev-rule init container run as root with every
  capability dropped and a read-only root filesystem.

## Snapshot CRDs

`crds/` holds the `snapshot.storage.k8s.io` CRDs of external-snapshotter
v8.6.0. Helm installs them on the first install only and never upgrades or
deletes them; apply a newer copy out of band
(`kubectl apply --server-side -f crds/`) when a release changes them.

## Upgrades

`./scripts/sync-upstream.sh do-csi [version]` re-vendors the upstream release
manifests under `vendor/<version>/`, bumps `appVersion`, re-splits the CRDs,
and syncs the sidecar image tags. `vendor/` is for diffing upstream releases
only: no template reads it and `.helmignore` keeps it out of the package. See
[CHANGELOG.md](CHANGELOG.md) for upgrade notes.

## License

Apache-2.0, matching upstream.
