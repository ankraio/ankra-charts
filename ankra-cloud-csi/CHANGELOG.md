# ankra-cloud-csi changelog

All notable changes to this chart will be documented in this file. Format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the chart
uses [Semantic Versioning](https://semver.org/).

The chart is maintained in [`ankraio/ankra-cloud-csi`](https://github.com/ankraio/ankra-cloud-csi)
(`charts/ankra-cloud-csi`) and copied here for each release; `appVersion` is the
driver image tag it installs.

## [Unreleased]

## [0.5.1] - 2026-12-28

### Fixed

- The controller's socket directory is an in-memory `emptyDir`. The Cluster
  Autoscaler does not remove a node that runs a pod with a disk-backed
  `emptyDir` (`skip-nodes-with-local-storage`), so an autoscaled node pool kept
  the node the controller ran on. Driver unchanged (v0.3.6).

## [0.5.0] - 2026-12-27

The first release with the current CSI sidecars. It contains 0.5.0-rc.1 and
0.5.0-rc.3 below, and driver v0.3.6.

### Fixed

- Driver v0.3.6: a new XFS volume mounts again on nodes with a Linux older than
  6.13. The driver's `mkfs.xfs` had turned on a feature those kernels refuse.
- Driver v0.3.6: a volume restored from a snapshot or cloned into a larger claim
  gets the claim's size. The claim said 20 GiB while the filesystem kept the
  source's 15 GiB.
- Driver v0.3.6: an XFS volume restored from a snapshot or cloned mounts on the
  node where its source is mounted.

Source: ankraio/ankra-cloud-csi#27.

### Upgrading

- From 0.4.0 or older: needs Kubernetes 1.34 or newer. The controller and the
  node DaemonSet roll once. Volumes stay mounted, and pods keep writing.
- With `helm upgrade --reuse-values`, Helm keeps the old chart's values, which
  have no `controller.leaderElection`, and stops with a `nil pointer` error. Use
  `--reset-then-reuse-values` instead.
- A volume that was restored too small grows the next time it is mounted on a
  node: restart its pod.
- An XFS volume that was created empty and never mounted holds no data. Delete
  its claim and create it again. Keep one that was restored or cloned from a
  volume in use: it holds the data of its source and mounts after the upgrade.
- After an upgrade, a drain or a lost node, a new controller pod waits up to
  about 45 s for the old leases. In this upgrade it waits up to 15 s, as before.

## [0.5.0-rc.3] - 2026-12-26

A pre-release like 0.5.0-rc.1 below: install it by its exact version.
0.5.0-rc.2 was published only to `share.ankra.cloud` and is contained in it.

### Fixed

- Driver v0.3.5: a volume that Ankra Cloud still calls attached after
  Kubernetes detached it is detached and deleted. Its delete was refused for
  good before, and its PersistentVolume stayed `Released`. The driver detaches
  it only from a node of its own cluster that reports the volume neither
  attached nor in use, and only when no second PersistentVolume names it.
  Source: ankraio/ankra-cloud-csi#26.
- A stall of the Kubernetes API server or etcd of 10 to 25 seconds no longer
  restarts the four controller sidecars. They hold their leader leases for
  45 s and try to renew them for 30 s, instead of 15 s and 10 s.
  Source: ankraio/ankra-cloud-csi#25.

### Security

- Driver v0.3.5 has `golang.org/x/net` and `golang.org/x/text` with the current
  security fixes. Source: ankraio/ankra-cloud-csi#24.

### Added

- `controller.leaderElection.leaseDuration`,
  `controller.leaderElection.renewDeadline` and
  `controller.leaderElection.retryPeriod` set those times.

### Upgrading

- The controller and the node DaemonSet roll once. In this upgrade the new
  sidecars wait up to about 15 s for the old leases, as before. After it, a new
  controller pod (a later upgrade, a drain, a lost node) waits up to about 45 s.
  A sidecar that restarts in the same pod takes its lease back at once.
- With `helm upgrade --reuse-values`, Helm keeps the old chart's values, which
  have no `controller.leaderElection`, and stops with a `nil pointer` error. Use
  `--reset-then-reuse-values` instead.
- If you change only one or two of the three times, keep the lease longer than
  the renew deadline, and that longer than 1.2 times the retry period, or the
  sidecars do not start.
- From 0.4.0 or older: read the notes of 0.5.0-rc.1 first.

## [0.5.0-rc.1] - 2026-11-30

A pre-release: the platform's chart float skips versions with a `-`, so a new
Ankra Cloud cluster does not move onto it. It is installed by its exact version
until provisioning, attach, resize and snapshots are proven on a real cluster
(bead ankra-1yp20.13.18); the same content is then released as 0.5.0.

### Security

- The six Kubernetes CSI sidecars move to their current releases, pinned by
  tag and digest, clearing CVE-2025-68121 and CVE-2026-33186 (CRITICAL), which
  every earlier chart carries:

  | Sidecar | Before | Now |
  | --- | --- | --- |
  | csi-provisioner | v5.2.0 | v6.4.1 |
  | csi-attacher | v4.8.1 | v4.13.1 |
  | csi-resizer | v1.13.2 | v2.3.1 |
  | csi-snapshotter | v8.2.1 | v8.7.1 |
  | csi-node-driver-registrar | v2.13.0 | v2.18.1 |
  | livenessprobe | v2.15.0 | v2.20.1 |

### Changed

- `kubeVersion` is `>=1.34.0-0`: external-provisioner v6 and external-resizer
  v2 need the `storage.k8s.io/v1` VolumeAttributesClass API. Ankra Cloud offers
  Kubernetes 1.35 to 1.37.
- The controller's ClusterRole adds `update` on `volumesnapshots`
  (external-provisioner's finalizer that keeps a snapshot while a volume is
  restored from it) and `update`/`patch` on `volumegroupsnapshotcontents` and
  their status (external-snapshotter v8 runs its group snapshot controller
  whenever those CRDs exist), as the sidecars' own RBAC asks.

Source: ankraio/ankra-cloud-csi#20.

### Upgrading

- Needs Kubernetes 1.34 or newer; Helm refuses the chart on an older cluster.
- Every flag the chart passes exists in the new releases, and no value
  changes. The controller and the node DaemonSet roll once.

## [0.4.0] - 2026-11-30

### Security

- The node plugin's livenessprobe listens on `127.0.0.1:9809` instead of every
  interface of the node: the node pod uses the host network, so `:9809` was
  reachable on the node's public and private addresses. The kubelet's probe
  sets `httpGet.host: 127.0.0.1`; the kubelet probes from the node's own network
  namespace, which for a host-network pod is the pod's, so it reaches the
  loopback listener. `node.healthz.port` and `node.healthz.bindAddress` set it
  (`""` listens on every interface again).

### Added

- Every sidecar has a CPU and memory request and a memory limit
  (`sidecars.<name>.resources`): 10m and 32Mi with a 256Mi limit for the
  controller sidecars, 10m and 16Mi with a 64Mi limit for the registrar and the
  node livenessprobe. No CPU limit.
- With `controller.replicas` above 1: a PodDisruptionBudget
  (`maxUnavailable: 1`, `controller.podDisruptionBudget.enabled`) and a
  preferred podAntiAffinity on the hostname merged into `controller.affinity`
  (`controller.spreadAcrossNodes`). The default stays one replica.
- `values.schema.json` types every value the chart reads; unknown keys are
  still accepted.
- helm-unittest suites for the controller, node, RBAC and
  PodDisruptionBudget (`tests/`, left out of the package).

Source: ankraio/ankra-cloud-csi#19.

### Upgrading

- Nothing to do. The node DaemonSet and the controller roll once for the new
  probe and resources. If something outside the node scraped `:9809` on the
  node's address, set `node.healthz.bindAddress=""`.

## [0.3.4] - 2026-11-30

### Fixed

- The attaches and detaches of one server run at once again, as the Ankra Cloud
  API runs them. 0.3.3 queued them, each holding the server until its hot-plug
  ended, and on a busy node `ControllerPublishVolume` and
  `ControllerUnpublishVolume` ran out their deadline. An attach or detach
  refused with 409 still waits for an operation that holds the server (start,
  stop, reboot, resize, ...) and is sent again, and never waits for another
  volume's attach or detach.

## [0.3.3] - 2026-11-30

### Fixed

- The controller stays inside the Ankra Cloud API's per-token rate limit
  instead of meeting it with `429 Too Many Requests`. Every request goes through
  one budget (80% of the `X-RateLimit-Limit` the API reports, or
  `controller.apiRequestsPerMinute`); a 429 or a nearly spent window pauses
  every request until `Retry-After` or the window's end, and the refused request
  is sent again.
- The request count no longer grows with the number of volumes in flight: one
  list of the account's active operations per poll answers for every wait,
  concurrent `CreateVolume` calls share listings of the storages, and a server
  read is reused for 5 minutes.
- `ControllerPublishVolume`, `ControllerUnpublishVolume` and `DeleteVolume` wait
  for an operation still working on the storage, so a retried publish no longer
  answers before the disk is plugged in.
- Attaches and detaches of one server are queued, and one refused with 409
  while another operation runs on the server waits for it and is sent again.

### Changed

- external-attacher runs 50 workers (`controller.attacherWorkers`) at 20
  Kubernetes API requests a second instead of 10 at 5. New values:
  `controller.attacherWorkers` (50) and `controller.apiRequestsPerMinute` (0).

## [0.3.2] - 2026-11-27

### Fixed

- `CreateVolume` leaves no storage behind when provisioning fails. A create that
  failed or timed out could leave a storage that nothing deleted afterwards: it
  kept its room in the pool, and new claims could wait for room that was not
  really in use. The driver now deletes a storage that failed to provision and
  answers `Internal` only once it is gone; until then, and whenever the API
  could not be asked, it answers `DeadlineExceeded`, `Aborted` or `Unavailable`,
  so external-provisioner keeps calling.
- A storage is created only by a `CreateVolume` call that finds none of the
  volume's name, so a retry no longer creates a second storage beside one that
  is still being deleted.
- `DeleteVolume` waits for a storage that is already being deleted instead of
  answering `FailedPrecondition` on every retry.
- An API error without an HTTP status and a 500 are answered `Unavailable`, not
  `Internal`. No template, value, storage class or credential changes.

## [0.3.1] - 2026-11-15

### Fixed

- A `local-nvme` volume refused because the Ankra Local pool of its node is full
  fails `CreateVolume` with `ResourceExhausted` again, so external-provisioner
  hands the claim back to the scheduler and the pod is placed on a node with
  room. The driver recognised that refusal by the wording of the API's `detail`.
  The API has since reworded the text and names the refusal in a `reason` member
  of its problem document, so the driver answered `FailedPrecondition` (for the
  API's 409) or `Unavailable` (for its 503) and the pod waited on the full node.
  The driver now reads `reason` (`not_available_in_zone` with 409,
  `capacity_unavailable` with 503) and still recognises the wording of an API
  that sends none. No template, value, storage class or credential changes.

## [0.3.0] - 2026-11-03

### Added

- Storage capacity tracking. The CSIDriver sets `storageCapacity: true` and the
  controller's external-provisioner runs with `--enable-capacity`
  (`--capacity-ownerref-level=2`, so the `CSIStorageCapacity` objects are owned by
  the controller Deployment), publishing one per node and StorageClass from the
  driver's new `GetCapacity`. The scheduler then binds a `WaitForFirstConsumer`
  claim only to a node with room for it. For `local-nvme` the capacity is the room
  left in the Ankra Local pool of the node's compute node, as the Ankra Cloud API
  computes it with the rule that refuses a volume with `409 the node's Ankra Local
  pool takes no new volumes`; before, a claim could be bound to a full node and
  wait until other volumes were deleted (15 to 19 minutes for CI workspaces on
  ankra-ci-sto1). Other tiers report the largest volume the API takes.
- Values `capacity.enabled` (default `true`), `capacity.pollInterval` (`30s`) and
  `capacity.cacheTTL` (`10s`, passed to the driver as `--capacity-cache-ttl`).
- A namespaced Role and RoleBinding for the controller: `csistoragecapacities`,
  and `get` on pods and ReplicaSets to find the owning Deployment.

### Changed

- Driver image `v0.3.0`, which needs the Ankra Cloud API's
  `GET /v1/servers/{id}/storage-capacity`. Against an API without it the driver
  reports every node as able to take the largest volume, as before capacity
  tracking. It keeps the Go 1.26.10 build of 0.2.2 and the `ResourceExhausted`
  answer of 0.2.3 for a node whose pool is full, which stays the fallback when
  two claims race for the last room on one host.

## [0.2.3] - 2026-11-02

### Fixed

- A local-nvme volume whose selected node sits on a host whose Ankra Local pool
  takes no new volumes now fails `CreateVolume` with `ResourceExhausted` instead
  of `FailedPrecondition`. external-provisioner then drops the PVC's selected
  node and the scheduler places the pod on a node whose host has room; before,
  the pod stayed Pending on the full node. Other conflicts keep
  `FailedPrecondition`.

## [0.2.2] - 2026-10-31

### Fixed

- Release builds use the digest-pinned Go 1.26.10 toolchain (GO-2026-6809) and
  golang.org/x/net 0.62.0 (GO-2026-6860, GO-2026-6866). No storage class,
  credential or volume configuration changes.

## [0.2.1] - 2026-10-31

### Fixed

- The driver's API client health-checks its HTTP/2 connection: a connection that
  stops answering is pinged after 15 seconds without a frame and closed when the
  ping goes unanswered for 10 seconds, so the next call dials a fresh one. Before,
  every call kept going onto the dead connection and timed out for minutes, and
  volumes stayed `Pending` the whole time. Image `v0.2.1`; no values or template
  changes.

## [0.2.0] - 2026-10-10

### Fixed

- A `local-nvme` volume is created on the compute node that runs the scheduled
  node's server (`create_storage` `placement.server_id`), so attaching it no
  longer fails with 409 Conflict.

### Changed

- The default StorageClass is the new `ankra-default`: it names no tier, so every
  volume gets its zone's default storage tier and a claim without a class works in
  a zone without Ankra Storage, where only `local-nvme` is offered.
  `ankra-standard` stays, no longer the default.
- Driver image `share.ankra.cloud/library/ankra-cloud-csi:v0.2.0`; the API client
  is regenerated from the current Ankra Cloud OpenAPI document.

## [0.1.0] - 2026-09-28

### Added

- First public release of the Ankra Cloud CSI driver `csi.ankra.cloud` (image
  `share.ankra.cloud/library/ankra-cloud-csi:v0.1.0`, linux/amd64 and linux/arm64):
  dynamic provisioning for the `standard`, `maxiops`, `hdd` and `local-nvme` tiers,
  hot-plug attach and detach, online expansion, snapshots, restore and clones.
- StorageClasses `ankra-standard` (default), `ankra-maxiops`, `ankra-hdd` and
  `ankra-local-nvme`, all `WaitForFirstConsumer`; the `ankra-snapshots`
  VolumeSnapshotClass when the snapshot API is served.
