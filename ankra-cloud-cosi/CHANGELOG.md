# ankra-cloud-cosi changelog

All notable changes to this chart will be documented in this file. Format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the chart
uses [Semantic Versioning](https://semver.org/).

The chart is maintained in [`ankraio/ankra-cloud-csi`](https://github.com/ankraio/ankra-cloud-csi)
(`charts/ankra-cloud-cosi`) and copied here for each release; `appVersion` is the
driver image tag it installs.

## [Unreleased]

## [0.3.2] - 2026-12-05

### Security

- Driver v0.2.1: a key the driver made for a BucketAccess is revoked when the
  BucketAccess goes, also when it was deleted while its key was being granted
  (the COSI v0.2.2 sidecar never asks to revoke it then) or when the revoke
  arrives without the key's id. Keys are named after the BucketAccess and the
  installation, a retried grant gets the same key, and every 10 minutes the
  driver revokes this installation's keys whose BucketAccess is gone. Before,
  such a key kept opening its bucket and counted against the zone's 500 keys.

### Changed

- The source chart in `ankraio/ankra-cloud-csi` now carries 0.3.1's text
  (install `cosi-controller` first), so this copy no longer differs from it
  except for this changelog and the README.

### Upgrading

- `helm upgrade` to 0.3.2. Keys the 0.3.0 and 0.3.1 driver (v0.2.0) left behind
  for a BucketAccess that is already gone carry no installation tag, so the
  driver cannot tell whose they are and leaves them: list the zone's keys
  (`GET /v1/object-storage/{zone}/bucket-keys`) and revoke any named
  `ba-<uid>` whose BucketAccess no longer exists.

## [0.3.1] - 2026-12-05

### Changed

- The README, the chart description and the install notes say to install the
  `cosi-controller` chart from this repository first: the COSI controller and
  CRDs v0.2.2, the release the pinned `objectstorage-sidecar` speaks. Before,
  the README applied a kustomization by hand. What the chart renders is
  unchanged.

Made in this repository only: the source chart in `ankraio/ankra-cloud-csi`
carries the same change in its next release.

### Upgrading

- Nothing to do: no rendered resource changes. A cluster whose COSI controller
  was applied by hand keeps it; `cosi-controller`'s README says how to move it
  to the chart.

## [0.3.0] - 2026-12-05

### Security

- Every BucketAccess gets an S3 key of its own that opens its bucket and nothing
  else. The object store enforces it, and deleting the BucketAccess revokes the
  key. Before, every access got the account's one key in the zone, which opens
  every bucket of the account there, and revoking did nothing.

### Changed

- The `ankra-objects-key` BucketAccessClass is created by default again
  (`bucketAccessClass.enabled: true`), since every key it hands out opens one
  bucket. A BucketAccess in a zone on the single-node S3 server is refused: that
  server has no keys to one bucket.
- Driver image v0.2.0.

Source: ankraio/ankra-cloud-csi#21.

### Upgrading

- Secrets granted by a chart before 0.3.0 hold the account's own key in the
  zone, and deleting their BucketAccess does not revoke it. Create those
  BucketAccesses again, then rotate the account's key
  (`POST /v1/object-storage/{zone}/rotate-keys`). Keys to one bucket survive the
  rotation.
- The class is created on upgrade unless `bucketAccessClass.enabled=false`.

## [0.2.1] - 2026-12-05

### Fixed

- The `artifacthub.io/images` annotation lists the `objectstorage-sidecar` image
  the chart installs with its digest
  (`v0.2.2@sha256:c7166a73a303c43c8c1dca3e81aacf2fa85e98b46bcab0b64249cde19fa67979`),
  not the bare tag. What the chart renders is unchanged.

Made in this repository only: the source chart in `ankraio/ankra-cloud-csi`
carries the same fix in its next release (ankraio/ankra-cloud-csi#21).

### Upgrading

- Nothing to do: no rendered resource changes.

## [0.2.0] - 2026-11-30

### Security

- The `ankra-objects-key` BucketAccessClass is no longer created by default
  (`bucketAccessClass.enabled: false`). Every BucketAccess of it gets the
  account's one S3 key in its zone, which opens every bucket of the account
  there, backup buckets included, so anyone allowed to create a BucketAccess in
  any namespace got all of them. NOTES and the README warn about it and say how
  to restrict who may create BucketAccesses.
- The driver's Secret rule drops `list`, `watch` and `patch`: the
  objectstorage sidecar v0.2.2 only gets, creates, updates and deletes the
  Secret a BucketAccess names. The rule stays cluster-wide because that Secret
  is written in the BucketAccess's namespace.

### Added

- `values.schema.json` types every value the chart reads; unknown keys are
  still accepted.
- helm-unittest suites for the classes, the RBAC and the Deployment (`tests/`,
  left out of the package).

Source: ankraio/ankra-cloud-csi#19.

### Upgrading

- Upgrading removes the `ankra-objects-key` BucketAccessClass. New
  BucketAccesses of it stop being granted; existing ones keep their Secrets,
  and since revoking does nothing, rotate the zone's key
  (`POST /v1/object-storage/{zone}/rotate-keys`) to cut them off. To keep the
  class, set `bucketAccessClass.enabled=true` and restrict who may create
  BucketAccesses first.

## [0.1.0] - 2026-11-10

### Added

- The COSI driver `cosi.ankra.cloud` for Ankra Cloud object storage: a
  `BucketClaim` creates an S3 bucket in the zone its `BucketClass` names, and a
  `BucketAccess` writes a Secret with the zone's endpoint and the account's key.
- One Deployment with the driver and the upstream `objectstorage-sidecar`
  v0.2.2 (pinned by digest), and the RBAC the sidecar needs.
- An example `ankra-objects` BucketClass (rendered when `bucketClass.zone` is
  set) and `ankra-objects-key` BucketAccessClass, both only when the cluster
  serves `objectstorage.k8s.io/v1alpha1`.
