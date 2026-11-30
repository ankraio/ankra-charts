# isms-builder

[ISMS Builder](https://github.com/coolstartnow/isms-builder) on Kubernetes -
the open-source ISO 27001 / NIS2 ISMS template builder (AGPL-3.0). Upstream
publishes a multi-arch container image but no Helm chart, so this one wraps it:

- **Digest-pinned image** - upstream's own `ghcr.io/coolstartnow/isms-builder`,
  pinned by digest so a moved tag cannot change what runs.
- **Non-root, restricted-profile runtime** - the image's docker-compose
  entrypoint starts as root to chown a bind mount; the chart bypasses it and
  runs the server directly as the image's `isms` user (uid 100), read-only
  root filesystem, no capabilities, satisfying the PodSecurity `restricted`
  profile.
- **Persistent by default** - JSON stores, the sqlite database and every
  uploaded file live on a PersistentVolumeClaim at `/app/data`, kept on
  uninstall (`persistence.retain`).
- **Managed secrets** - `JWT_SECRET` (required), `DB_PASS` and `SMTP_PASS`
  come from a Secret you manage or an ExternalSecret; inline values are
  refused unless waived.
- **Network-restricted** - a default NetworkPolicy limits the pod to DNS and
  its own namespace in both directions; an ISMS holds your security records
  and has no business on the open internet.

## Quick start

```bash
kubectl create namespace isms
kubectl -n isms create secret generic isms-credentials \
  --from-literal=JWT_SECRET="$(openssl rand -base64 48)"

helm repo add ankra https://ankraio.github.io/ankra-charts
helm install isms ankra/isms-builder -n isms \
  --set secrets.existingSecret=isms-credentials
```

Then open the app (see the release notes for the URL) and log in.

### Change the demo passwords first

**A fresh installation is upstream's demo state and answers to publicly
documented accounts: `admin`/`adminpass` (administrator) plus `alice`, `bob`,
`carla` and `dana` with `<name>pass`.** Upstream has no setting to seed a
different initial password, so the chart cannot remove them for you. Before
anyone else can reach the Service:

1. Log in as `admin` and choose "start with an empty system".
2. On the `json` backend, Administration -> Maintenance -> Demo reset switches
   the instance to production: it deletes every demo account except `admin`,
   the demo passwords are refused from then on, and `admin` must set a new
   password at the next login. On the other backends, delete the demo accounts
   and set a new `admin` password under Administration -> Users.
3. Locked out (an account that still has its demo password in production
   cannot log in)? Run `node scripts/set-password.js <user>` in the pod
   (`kubectl exec -it deploy/<release>-isms-builder -- ...`) and restart the
   Deployment straight after - the running server keeps users in memory.

Do not publish the app before step 2. That is why an Ingress needs TLS: with
`ingress.enabled=true` the render is refused without an `ingress.tls` entry
(waiver `hardening.allowIngressWithoutTls`, for TLS that ends in front of the
Ingress controller), and `TRUST_PROXY` defaults to `1` so the app marks its
session cookie `Secure` behind the Ingress.

## Storage backends

| `storage.backend` | Records live in | Notes |
| --- | --- | --- |
| `json` (default) | JSON files on the data volume | Upstream's default; zero dependencies |
| `sqlite` | SQLite on the data volume | Single file, `data/isms.db` |
| `postgres` | PostgreSQL | Needs `storage.database.host` + `DB_PASS` in the Secret |
| `mariadb` | MariaDB | Needs `storage.database.host` + `DB_PASS` in the Secret |

Uploaded files (GDPR documents, guidance attachments, template files) stay on
the data volume with **every** backend, so persistence matters even with an
external database. That is also why `replicaCount` is fixed at 1 - a second
replica would hold a different ISMS; the render refuses it.

## Hardening guardrails

`helm template`/`install` fails with a named reason instead of shipping a
weaker Deployment. Each rule has its own waiver under `hardening.*`:

| Refused | Waiver |
| --- | --- |
| No `JWT_SECRET` source | none - it signs every login token |
| `image.tag` without `image.digest` | `allowMutableImageTag` |
| Inline `secrets.<KEY>` values | `allowInlineSecrets` |
| Root, writable rootfs, added capabilities, mounted SA token | `allowPrivilegedRuntime` |
| `networkPolicy.enabled=false` | `allowUnrestrictedNetwork` |
| `ingress.enabled=true` without `ingress.tls` | `allowIngressWithoutTls` |
| Inline `secrets.JWT_SECRET` shorter than 32 characters | none - the server refuses to start with it |
| `replicaCount != 1`, SQL backend without host/`DB_PASS` | none - they do not work |

## Secrets

Every key of the configured Secret lands in the container environment:

| Key | Required | Used for |
| --- | --- | --- |
| `JWT_SECRET` | always | signs login tokens; at least 32 characters (`openssl rand -hex 32`) or the server exits at start-up; rotate to invalidate all sessions |
| `DB_PASS` | `postgres` / `mariadb` backends | database password |
| `SMTP_PASS` | when `smtp.user` is set | SMTP authentication |

Point `secrets.existingSecret` at a Secret you manage (SOPS, sealed-secrets,
Vault), or let the External Secrets Operator deliver it via
`externalSecret.*` - see `values-examples/production.yaml`.

## Database TLS

`storage.database.ssl: true` renders `DB_SSL=true`, and since upstream 1.84
the server verifies the database certificate on postgres as well as mariadb.
For a private CA, mount it and point `storage.database.sslCaFile` at the PEM
file (`DB_SSL_CA`); `values-examples/production.yaml` does this for a
CloudNativePG cluster's `<cluster>-ca` Secret.
`storage.database.sslRejectUnauthorized: false` turns verification off and is
only for a deliberate, documented exception.

## Reaching out: SMTP, external databases

The default NetworkPolicy allows egress only to DNS and the pod's own
namespace. An SMTP relay, an Ollama endpoint or a database in another
namespace needs an explicit `networkPolicy.egress.extra` rule - see the
commented example in `values-examples/postgres.yaml`.

## Values examples

| File | Shows |
| --- | --- |
| `values-examples/minimal.yaml` | smallest guardrail-satisfying install |
| `values-examples/postgres.yaml` | PostgreSQL backend next to the app |
| `values-examples/production.yaml` | ESO secrets, TLS Ingress, postgres, real client addresses |

## Verifying what you install

The chart is also published as an OCI artifact with keyless signatures:

```bash
helm pull oci://ghcr.io/ankraio/ankra-charts/isms-builder
```

See the [repository README](https://github.com/ankraio/ankra-charts#verifying-a-published-chart)
for signature verification.
