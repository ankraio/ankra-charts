# ankra-cloud-cosi

The Kubernetes [COSI](https://github.com/kubernetes-sigs/container-object-storage-interface) driver `cosi.ankra.cloud`
for [Ankra Cloud](https://cloud.ankra.app) object storage. A `BucketClaim` gets an S3 bucket in an Ankra Cloud zone; a
`BucketAccess` gets a Secret with the S3 endpoint and a key for it. The driver talks only to the public Ankra Cloud
API, with a customer API token, and to the zone's S3 endpoint.

The driver is in preview: COSI's API (`objectstorage.k8s.io/v1alpha1`) is alpha.

Source of truth: [github.com/ankraio/ankra-cloud-csi](https://github.com/ankraio/ankra-cloud-csi)
(`charts/ankra-cloud-cosi`). This directory is a copy made for each release; change the chart there, not here.

## Install

1. The COSI CRDs and controller, release v0.2.2 (the `v1alpha1` API the driver and its pinned sidecar speak), with the
   [`cosi-controller`](../cosi-controller/README.md) chart. Once per cluster; uninstalling it keeps the CRDs:

   ```bash
   helm repo add ankra https://ankraio.github.io/ankra-charts
   helm repo update
   helm install cosi-controller ankra/cosi-controller --version 0.2.2 \
     -n container-object-storage-system --create-namespace
   ```

2. The driver, with an API token whose user can operate object storage (**Settings → API tokens** in the console).
   It reads the token the same way as the `ankra-cloud-csi` chart, so one Secret serves both:

   ```bash
   kubectl -n kube-system create secret generic ankra-cloud-csi-api --from-literal=token=<token>
   helm install ankra-cloud-cosi ankra/ankra-cloud-cosi -n kube-system \
     --set api.existingSecret=ankra-cloud-csi-api --set bucketClass.zone=<zone>
   ```

The chart is also published as an OCI artifact:

```bash
helm install ankra-cloud-cosi oci://share.ankra.cloud/charts/ankra-cloud-cosi --version 0.3.2 -n kube-system \
  --set api.existingSecret=ankra-cloud-csi-api --set bucketClass.zone=<zone>
```

It runs one Deployment: the driver and the upstream `objectstorage-sidecar` (pinned by digest), with the RBAC the
sidecar needs. With `bucketClass.zone` set it creates the `ankra-objects` BucketClass, and it creates the
`ankra-objects-key` BucketAccessClass unless `bucketAccessClass.enabled=false`. Both are rendered only when the cluster
serves the COSI API.

## What a key opens

Every BucketAccess gets an S3 key of its own. The object store itself holds it to the access's bucket: it reads, writes,
lists and deletes objects there, and is refused every other bucket, listing or creating buckets, and the bucket's own
settings. Deleting the BucketAccess revokes the key at once; the objects stay. The account's own key, which opens every
bucket, stays with the driver.

From driver v0.2.1 (chart 0.3.2) that also holds for a BucketAccess deleted while its key was being made, which the
COSI v0.2.2 sidecar never asks to revoke: the driver names each key after its BucketAccess and this installation
(`ba-<uid>-<tag>`), a grant that is retried gets the same key, and every 10 minutes (`-reap-interval`) it revokes the
keys of this installation whose BucketAccess is gone or being deleted. Keys of another cluster on the same account are
left alone. The [driver's README](https://github.com/ankraio/ankra-cloud-csi#object-storage-cosi) has the details.

- The key cannot set an ACL, and an upload that makes its object public with a canned ACL or a grant header is refused.
  The store does not check those on a copy, on starting a multipart upload, or on a browser (POST) upload, so whoever
  holds the key can still make objects of its bucket readable by anyone, and they stay so after the key is revoked.

- The credentials Secret is written into the BucketAccess's namespace, so everyone who can read Secrets there can read
  that bucket's key.
- Creating a BucketAccess needs `create` on `bucketaccesses` (API group `objectstorage.k8s.io`), which Kubernetes'
  built-in `admin` and `edit` roles do not cover. COSI v0.2.2 lets a BucketClaim in any namespace take over an existing
  Bucket by name (`existingBucketName`). Bucket names hold a random UID, so allow `get` and `list` on the cluster-scoped
  `buckets` only to those who may open every bucket COSI made, and `create` on them only to cluster admins.
- **Secrets granted before chart 0.3.0** hold the account's own key in the zone, and deleting their BucketAccess does
  not revoke it. Create each of those BucketAccesses again, then rotate the account's key with
  `POST /v1/object-storage/{zone}/rotate-keys`. Keys to one bucket survive the rotation.

The driver's own RBAC can get, create, update and delete Secrets by name in every namespace (the sidecar writes the
credentials Secret wherever the BucketAccess is), but cannot list or watch them.

## Claim a bucket

```yaml
apiVersion: objectstorage.k8s.io/v1alpha1
kind: BucketClaim
metadata:
  name: uploads
spec:
  bucketClassName: ankra-objects
  protocols: ["S3"]
---
apiVersion: objectstorage.k8s.io/v1alpha1
kind: BucketAccess
metadata:
  name: uploads
spec:
  bucketClaimName: uploads
  bucketAccessClassName: ankra-objects-key
  credentialsSecretName: uploads-s3
  protocol: S3
```

The Secret `uploads-s3` holds one key, `BucketInfo`: a JSON document whose `spec.secretS3` has `endpoint`, `region`
(`us-east-1`), `accessKeyID` and `accessSecretKey`, and whose `spec.bucketName` is the bucket's name. Use path-style
addressing.

## Values

| Value | Default | What it sets |
| --- | --- | --- |
| `api.url` | `https://cloud.ankra.app` | The Ankra Cloud API. |
| `api.existingSecret` / `api.existingSecretKey` | `""` / `token` | A Secret holding the API token. Preferred over `api.token`. |
| `api.token` | `""` | The API token, when the chart should create the Secret. |
| `bucketClass.zone` | `""` | The zone of the example BucketClass's buckets. The class is rendered only when set. |
| `bucketClass.bucketNamePrefix` | `""` | Starts every bucket name of the class. Optional. |
| `bucketClass.deletionPolicy` | `Delete` | `Delete` removes an empty bucket with its claim; the driver never deletes objects. |
| `bucketAccessClass.enabled` | `true` | Create the `ankra-objects-key` BucketAccessClass. Every access of it gets a key to its own bucket; see [What a key opens](#what-a-key-opens). |
| `bucketAccessClass.name` | `ankra-objects-key` | Its name. |

`values.yaml` documents the rest (image, sidecar, resources, scheduling).

## Limitations

- **No keys on single-node zones.** Only replicated object storage (backend `rgw`) can hold a key to one bucket. In a
  zone on the single-node S3 server buckets are created and deleted, and a BucketAccess is refused.
- **500 keys per zone.** An account has at most 500 bucket keys in a zone.
- **The bucket name in the Secret.** COSI writes the Kubernetes Bucket object's name into `spec.bucketName`. It
  differs from the real bucket name when the zone requires a bucket prefix, when `bucketNamePrefix` is set, or when the
  name is longer than 63 characters. Read the real name from the Bucket's `status.bucketID` (`<zone>/<bucket name>`).
- **Private certificate authorities.** COSI's credential format has no field for a CA. When the zone's endpoint uses
  one (`certificate_authority` of `GET /v1/object-storage`), the workload must trust it itself.
- **Quotas.** There are no per-bucket quotas, only the account's quota in the zone.
- **Deleting.** A bucket is deleted only when it is empty.
