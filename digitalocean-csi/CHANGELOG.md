# digitalocean-csi changelog

All notable changes to this chart will be documented in this file. Format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the chart
uses [Semantic Versioning](https://semver.org/).

The chart's `appVersion` tracks upstream
[`digitalocean/csi-digitalocean`](https://github.com/digitalocean/csi-digitalocean)
releases. `scripts/sync-upstream.sh do-csi` re-vendors the release manifests
under `vendor/<version>/`, re-splits the snapshot CRDs into `crds/` and bumps
the chart.

## [Unreleased]

## [0.2.0] - 2026-11-30

### Changed

- **Kubernetes 1.34 or newer** (`kubeVersion: ">=1.34.0-0"`, was `>=1.27`).
  csi-provisioner v6 (shipped since chart 0.1.0) states 1.34 as its minimum:
  it uses the `storage.k8s.io/v1` VolumeAttributesClass API, GA from 1.34.
  On 1.27-1.33 the chart installed but the provisioner could not work. Helm
  now refuses the install instead.
- **DO CSI driver v4.22.0** (was v4.18.0), pinned by digest
  (`docker.io/digitalocean/do-csi-plugin`, multi-arch index
  `sha256:30178a77…9c7743`). Upstream changes in between:
  - v4.19.0: Go 1.27, CSI spec v1.13, Kubernetes 1.37 libraries.
  - v4.20.0: fixes a race in `NodeStageVolume` that could reformat a volume
    holding data when its `/dev/disk/by-id` link was not there yet. The node
    plugin waits for the device (new flag `--device-wait-timeout`, default
    30s), refuses to format unless the first 1 MiB is zeros, and now honours
    `--validate-attachment`.
  - v4.21.0: images are also published to
    `ghcr.io/digitalocean-packages/do-csi-plugin`, and upstream's manifests
    use that. This chart stays on Docker Hub (same release, separately built
    digest); point `images.csiDriver` at GHCR to switch.
  - v4.22.0: `ControllerPublishVolume` calls Attach directly instead of
    trusting the possibly stale `droplet_ids` of the volume
    (`--attach-volume-directly`, default `true`). Set
    `controller.extraArgs: ["--attach-volume-directly=false"]` to restore the
    old pre-check.
- **Sidecars from upstream's v4.22.0 manifest**, now pinned by digest (the
  multi-arch index of each tag):

  | Image | 0.1.1 | 0.2.0 |
  | -- | -- | -- |
  | `csi-provisioner` | v6.2.0 | v6.3.0 |
  | `csi-attacher` | v4.11.0 | v4.13.0 |
  | `csi-snapshotter` | v8.5.0 | v8.6.0 |
  | `csi-resizer` | v2.1.0 | v2.2.1 |
  | `csi-node-driver-registrar` | v2.16.0 | v2.18.0 |
  | `snapshot-controller` | v8.5.0 | v8.6.0 |
  | `do-csi-plugin` | v4.18.0 | v4.22.0 |
  | `alpine` (udev init container) | `3` (floating) | 3.24.4 |

  No flag changes for the sidecars. The resizer's ClusterRole gains read-only
  `volumeattributesclasses` (`get`, `list`, `watch`), which external-resizer
  v2.2's own RBAC carries and upstream DigitalOcean's manifest omits.
- **Snapshot CRDs** in `crds/` are unchanged: they are already identical to
  external-snapshotter v8.6.0's `snapshot.storage.k8s.io` CRDs, the version
  of the shipped snapshot-controller and csi-snapshotter.

### Security

- **Restricted controller pod.** The controller StatefulSet had no
  securityContext. Every container in it (the four sidecars and the DO
  plugin, which in controller mode only calls the DigitalOcean API) now runs
  as user and group 65532 with `fsGroup: 65532`, `runAsNonRoot`, a read-only
  root filesystem, no privilege escalation, no capabilities and the
  `RuntimeDefault` seccomp profile (`controller.podSecurityContext`,
  `controller.securityContext`). All containers share one user so the
  sidecars can connect to the plugin's socket in the shared emptyDir.
- **Restricted snapshot-controller** (`snapshotController.podSecurityContext`,
  `snapshotController.securityContext`): same settings, user 65532.
- **node-driver-registrar** (`node.registrarSecurityContext`): read-only root
  filesystem, no privilege escalation, no capabilities, `RuntimeDefault`
  seccomp. It stays root (the image's user): it connects to the privileged
  plugin's root-owned socket and writes into the kubelet's root-owned
  `plugins_registry`, which root as owner can do without capabilities.
- **udev-rule init container**: `alpine:3.24.4` by digest instead of floating
  `alpine:3`. It still runs as root (it deletes
  `/etc/udev/rules.d/99-digitalocean-automount.rules` on the host) but drops
  every capability, cannot escalate, has a read-only root filesystem and the
  `RuntimeDefault` seccomp profile (`node.automountUdevDeleter.securityContext`).
- The node plugin stays `privileged` with `SYS_ADMIN`: it formats and mounts
  block devices. Its securityContext is now a value
  (`node.pluginSecurityContext`) with the same default.

### Added

- `controller.extraArgs` and `node.extraArgs`: extra DO plugin flags,
  appended after the chart's.
- `values.schema.json` (credentials, images, digests, storage and snapshot
  classes, and the shape of every block).
- `.helmignore`, so `vendor/` (every vendored upstream release), `tests/` and
  this file stay out of the published package. No template reads `vendor/`.

### Notes

- `snapshotController.enabled` (default `true`) already turns the bundled
  snapshot-controller off. It is a cluster singleton: disable it when the
  cluster already runs one, for example from upcloud-csi or a standalone
  external-snapshotter install.

### Upgrading

- **Check the cluster version first.** On Kubernetes older than 1.34, Helm
  refuses the upgrade. 0.1.x ran an unsupported provisioner there;
  upgrade Kubernetes, then the chart.
- **Snapshot CRDs:** Helm installs `crds/` only on a first install and never
  upgrades them. The files did not change in this release, so there is
  nothing to apply. When a future release changes them, apply them out of
  band: `kubectl apply --server-side -f crds/` from the chart (or let the
  platform's CRD step do it).
- The controller pod changes user (root to 65532) and is replaced by a normal
  StatefulSet rollout; its socket lives in an emptyDir, so nothing on disk
  carries over. Volumes already attached and mounted are not touched by the
  controller restart.
- If you override `controller.podSecurityContext`, keep every controller
  container on one user (or root): a sidecar running as a different
  non-root user cannot connect to the plugin's socket.
- `podSecurityContext` / `securityContext` overrides replace the defaults
  wholesale.

## [0.1.1] - 2026-08-31

### Changed

- DO CSI driver v4.18.0 and its sidecars (upstream sync).

## [0.1.0] - 2026-07-06

### Added

- Initial chart, vendored from the upstream v4.17.0 release manifests.
