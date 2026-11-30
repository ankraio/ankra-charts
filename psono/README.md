# psono

[![Helm chart](https://img.shields.io/badge/helm-chart-blue)](../README.md) ![Apache 2.0](https://img.shields.io/badge/license-Apache--2.0-blue)

[Psono](https://psono.com/) — self-hosted password manager — packaged as a
Helm chart. Bundles the server, web client and (optional) admin client
behind a single Ingress (Traefik by default, TLS on), with restricted
security contexts, no ServiceAccount tokens, NetworkPolicies and every image
pinned by digest.

> Upgrading from 1.x? Read the
> [2.0.0 upgrade notes](https://github.com/ankraio/ankra-charts/blob/main/psono/CHANGELOG.md#upgrading-from-1x) first: the server
> moves two majors (5.0.0 to 7.5.12) and migrates your database on start, so
> take a database backup before you upgrade.

This chart is **bring-your-own**:

- PostgreSQL — you provide a Secret with the connection details.
- Psono secret keys — you provide a Secret with the Django + Psono crypto
  material.
- SMTP — optional, you provide a Secret if you want outbound mail.

## TL;DR

```bash
# 1. Make sure your Psono PostgreSQL Secret and secret-keys Secret already
#    exist in the target namespace (see "Required Secrets" below).

# 2. Install the chart from GHCR.
helm install psono oci://ghcr.io/ankraio/ankra-charts/psono \
  --version 2.0.0 \
  -n psono --create-namespace \
  --set base_url=https://psono.example.com \
  --set domain=example.com \
  --set ingress.enabled=true \
  --set ingress.tls.clusterIssuer=letsencrypt-prod
```

## Requirements

| Requirement | Notes |
|---|---|
| Kubernetes | `>= 1.29` (enforced by `Chart.yaml`'s `kubeVersion`). Ingress renders `networking.k8s.io/v1`. |
| PostgreSQL | **14 or newer** (server 7.x runs Django 5.2). Externally managed (e.g. CloudNativePG, Zalando, Crunchy, RDS). The chart only consumes a Secret. |
| Ingress controller | Traefik by default (`ingress.ingressClassName: traefik`). The chart renders a Traefik `StripPrefix` Middleware that strips `/server` before it reaches the Psono server. Other controllers work — override the class and add controller-specific annotations via `ingress.annotations` (the server expects the `/server` prefix to be stripped). |
| cert-manager | Optional. TLS is on by default: the Ingress references a TLS Secret named after `base_url`'s host (override with `ingress.tls.secretName`). Set `ingress.tls.clusterIssuer` to have cert-manager issue it. |
| CNI with NetworkPolicy support | Recommended. The chart's NetworkPolicies are on by default; on a CNI without NetworkPolicy support they are ignored. |

## Required Secrets (Bring Your Own)

Names are configurable via `server.secret_keys_secret_name`,
`server.database_secret_name` and `server.email_secret_name`.

### `psono-secret` — server crypto material

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: psono-secret
type: Opaque
stringData:
  secret_key: "<django SECRET_KEY>"
  activation_link_secret: "<random 32+ char string>"
  db_secret: "<random 32+ char string>"
  email_secret_salt: "<random 32+ char string>"
  public_key: "<nacl public key hex>"
  private_key: "<nacl private key hex>"
```

The `public_key` / `private_key` pair is generated once during initial
Psono setup — see the upstream
[server install docs](https://doc.psono.com/admin/installation/install-server-ce.html#installation-with-docker).

### `psono-database-secret` — PostgreSQL connection

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: psono-database-secret
type: Opaque
stringData:
  name: psono
  username: psono
  password: "<db password>"
  host: psono-postgresql.psono.svc.cluster.local
  port: "5432"
  engine: django.db.backends.postgresql
```

### `psono-email-secret` — SMTP (optional)

Set `server.email_secret_name` to the Secret's name and the server reads
`PSONO_EMAIL_*` from it. `from` and `host` are required, the other keys are
optional (Psono's defaults apply when a key is missing). When it is set the
server's NetworkPolicy also opens the SMTP ports (25, 465, 587).

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: psono-email-secret
type: Opaque
stringData:
  from: noreply@example.com
  host: smtp.example.com
  port: "587"
  use_tls: "True"
  use_ssl: "False"
  user: psono
  password: "<smtp password>"
  backend: django.core.mail.backends.smtp.EmailBackend
```

## Install

### From GHCR (OCI)

```bash
helm install psono oci://ghcr.io/ankraio/ankra-charts/psono \
  --version 2.0.0 \
  -n psono --create-namespace \
  -f my-values.yaml
```

Private clusters need a registry login first:

```bash
helm registry login ghcr.io -u <github-user> -p <github-pat-with-read:packages>
```

### From source (local checkout)

```bash
helm install psono ./psono -n psono --create-namespace -f my-values.yaml
```

## Components

| Component | Default image | Toggle | Service port |
|---|---|---|---|
| Server | `psono/psono-server:7.5.12` (by digest) | `server.enabled=true` | `10100` |
| Web client | `psono/psono-client:4.9.9` (by digest) | `webclient.enabled=true` | `10101` |
| Admin client | `psono/psono-admin-client:1.10.6` (by digest) | `adminClient.enabled=false` | `10102` |

When `ingress.enabled=true`, a single Ingress fronts all three under one
host (`base_url`), all with `pathType: Prefix`:

- `/server` → server (the `/server` prefix is stripped by a Traefik
  Middleware before the request reaches the server)
- `/portal` → admin client (when enabled)
- `/` → web client (catch-all, registered last)

ConfigMap changes roll the web client / admin client Deployments
automatically via a `checksum/config` pod annotation. The server's probes
are TCP checks on its port (`server.startupProbe`, `server.livenessProbe`,
`server.readinessProbe`; set to `null` to disable): Psono throttles
`/healthcheck/` to 61 requests an hour per client IP, and with
`allowed_hosts` narrowed to the public host Django rejects the pod-IP Host
header an HTTP probe sends. The startup probe gives the database migrations
up to 10 minutes. The server Deployment uses the `Recreate` strategy so the
old pod is gone before the new one migrates the schema.

## Security

| Control | Server | Web client / admin client |
|---|---|---|
| Image | pinned by digest | pinned by digest |
| User | uid 0 (see below) | uid/gid 101 (`nginx`), `runAsNonRoot` |
| Root filesystem | read-only; `/tmp` and `/var/www/html` are emptyDirs | read-only; `/tmp` and `/var/cache/nginx` are emptyDirs |
| Capabilities | all dropped except `NET_BIND_SERVICE` | all dropped |
| Privilege escalation, seccomp | off, `RuntimeDefault` | off, `RuntimeDefault` |
| ServiceAccount token | not mounted | not mounted |
| NetworkPolicy ingress | ingress controller namespace(s) and this release, port 80 | same, port 8080 |
| NetworkPolicy egress | DNS, database port, SMTP when email is configured, HTTPS to public addresses | none |

The upstream server image cannot run as a non-root user: its code and
settings live under `/root` (mode `0700`) and it binds port 80. The chart
therefore runs it as uid 0 with every capability dropped except
`NET_BIND_SERVICE`, which meets the Pod Security **baseline** level, not
**restricted**. The clients run nginx with the chart's own unprivileged
`nginx.conf` (listening on 8080) and their `config.json` mounted from the
ConfigMap, instead of the image's `/root/cmd.sh`, which writes into the image
filesystem as root.

### NetworkPolicy

On by default (`networkPolicy.enabled`). Ingress is admitted from the
namespaces in `networkPolicy.ingress.controllerNamespaces` (default
`traefik`, where Ankra clusters run Traefik) and from pods of this release.
Adjust it to your ingress controller, e.g. `kube-system` for k3s's bundled
Traefik or `ingress-nginx`. A NodePort/LoadBalancer Service or a
hostNetwork controller needs an `ipBlock` in `networkPolicy.ingress.extra`.

The server may reach DNS (`networkPolicy.egress.allowDns`), the database
ports (`networkPolicy.egress.database`, 5432 to any destination unless you
narrow `to`), SMTP when email is configured (`networkPolicy.egress.smtp`) and
HTTPS on public addresses (`networkPolicy.egress.https`, private ranges and
the metadata endpoint excluded). Anything else goes in
`networkPolicy.egress.extra`, e.g. Redis or an LDAP server.

## Configuration reference

See [`values.yaml`](values.yaml) for the full list. Key knobs:

| Key | Default | Description |
|---|---|---|
| `base_url` | `""` (REQUIRED) | Public URL, e.g. `https://psono.example.com`. Used in env vars, Ingress host and TLS secret name. |
| `domain` | `""` | Default user domain, surfaced to the web/admin clients. |
| `imagePullSecrets` | `[]` | Pull secrets for all components (override per component with e.g. `server.imagePullSecrets`). |
| `ingress.enabled` | `false` | Render the shared Ingress object (requires `base_url`). |
| `ingress.ingressClassName` | `"traefik"` | IngressClass to bind. With `traefik`, a StripPrefix Middleware for `/server` is rendered and attached automatically. |
| `ingress.tls.enabled` | `true` | Add a `tls:` block keyed off `base_url`'s host. |
| `ingress.tls.secretName` | `""` | TLS secret name; defaults to the host derived from `base_url`. |
| `ingress.tls.clusterIssuer` | `""` | cert-manager ClusterIssuer; adds the `cert-manager.io/cluster-issuer` annotation. |
| `ingress.allowInsecure` | `false` | Allow an Ingress without TLS. Without it, `ingress.tls.enabled=false` refuses to render. |
| `networkPolicy.enabled` | `true` | Render the NetworkPolicies (see [NetworkPolicy](#networkpolicy)). |
| `networkPolicy.ingress.controllerNamespaces` | `["traefik"]` | Namespaces whose pods may reach the components. |
| `networkPolicy.egress.database.ports` / `.to` | `[5432]` / `[]` | Database egress; empty `to` means any destination on these ports. |
| `server.enabled` | `true` | Render the server Deployment/SA/Service. |
| `server.replicas` | `1` | Server replica count. |
| `server.image.tag` / `server.image.digest` | `7.5.12` / `sha256:7266…` | Server image. When you override the tag, set the digest too (or `""` to pull by tag): the runtime pulls by digest. |
| `server.startupProbe` / `server.livenessProbe` / `server.readinessProbe` | TCP on `http` | Server probes; set to `null` to disable. |
| `server.strategy` | `{type: Recreate}` | Deployment strategy; Recreate because the server migrates the database on start. |
| `server.allowed_hosts` | `""` | Comma-separated `PSONO_ALLOWED_HOSTS`; empty means the host of `base_url`. |
| `server.allowed_domains` | `[]` | List of allowed domains, rendered comma-separated into `PSONO_ALLOWED_DOMAINS`. |
| `server.allow_registration` | `false` | Allow new-user self-registration on the server. |
| `server.multifactor_enabled` | `true` | Enable MFA on the server. |
| `server.allowed_second_factors` | `"google_authenticator"` | Comma list of allowed second factors. |
| `server.secret_keys_secret_name` | `psono-secret` | Secret with `secret_key`, `activation_link_secret`, `db_secret`, `email_secret_salt`, `public_key`, `private_key`. |
| `server.database_secret_name` | `psono-database-secret` | Secret with `name`, `username`, `password`, `host`, `port`, `engine`. |
| `server.email_secret_name` | `""` | Secret with the SMTP settings; when set, `PSONO_EMAIL_*` are read from it. |
| `server.env` | `{}` | Arbitrary extra env vars (e.g. `PSONO_*`) as key/value pairs. |
| `server.extraSecretEnvironmentVars` | `[]` | Project arbitrary `PSONO_*` env vars from existing Secrets. |
| `webclient.enabled` | `true` | Render the web client Deployment/SA/Service/ConfigMap. |
| `webclient.replicas` | `1` | Web client replica count. |
| `webclient.image.tag` / `webclient.image.digest` | `4.9.9` / `sha256:049c…` | Web client image. |
| `webclient.containerPort` | `8080` | Port nginx listens on inside the pod (the Service port is unchanged). |
| `webclient.title` | `"Password Manager"` | Backend server title shown in the clients. |
| `webclient.allow_custom_server` | `true` | Surface the "custom server" picker in the web UI. |
| `webclient.allow_registration` | `false` | Allow registration in the web client UI. |
| `webclient.allow_lost_password` | `true` | Show the lost-password flow. Psono's recovery uses the user's offline recovery code, not email. |
| `webclient.disableServiceWorker` | `false` | Blank the web client's service-worker loader. |
| `webclient.disable_download_bar` | `false` | Hide the download bar in the web client UI. |
| `webclient.authentication_methods` | `["AUTHKEY"]` | Auth methods exposed in the web client config. |
| `adminClient.enabled` | `false` | Render the admin client Deployment/SA/Service/ConfigMap. |
| `adminClient.replicas` | `1` | Admin client replica count. |
| `adminClient.image.tag` / `adminClient.image.digest` | `1.10.6` / `sha256:b332…` | Admin client image. |
| `adminClient.containerPort` | `8080` | Port nginx listens on inside the pod. |

Both client ConfigMaps (web + admin portal) are rendered from the same
`webclient.*` options. `values.schema.json` rejects unknown keys and
malformed values.

## Uninstall

```bash
helm uninstall psono -n psono
```

The bring-your-own PostgreSQL and Secrets are not touched.

## See also

- Upstream Psono [server install docs](https://doc.psono.com/admin/installation/install-server-ce.html).
- Sibling charts in this repo: [`upcloud-ccm`](../upcloud-ccm/README.md),
  [`upcloud-csi`](../upcloud-csi/README.md),
  [`cloudflare-operator`](../cloudflare-operator/README.md).
