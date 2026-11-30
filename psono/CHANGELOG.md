# psono changelog

All notable changes to this chart will be documented in this file. Format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the chart
uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [2.0.0] - 2026-11-30

A major release: the server moves two majors and the chart's defaults are
now hardened. Read [Upgrading from 1.x](#upgrading-from-1x) before you
upgrade.

### Security

- Images to current, each pinned by its multi-arch index digest:
  - server `psono/psono-server` 5.0.0 → **7.5.12**
    (`sha256:7266c3abff14665053b297698704684c74a30b4cca77a768e815dcc0ad7bdf85`).
    Two majors of fixes, among them read-permission bypasses when moving
    secret and file links (7.5.12), API key permission enforcement (7.3.2,
    7.3.4, 7.4.3), inactive second factors accepted at login (7.5.5), other
    devices kept logged in after a password change (7.4.5), user iteration on
    unregister (7.0.0), and a long run of vulnerable-library upgrades.
  - web client `psono/psono-client` 3.6.2 → **4.9.9**
    (`sha256:049c9bc81d7ad1e184432be58fd86755ef5e3fad1bc00ff9d559d7b3079fba45`).
  - admin client `psono/psono-admin-client` 1.7.12 → **1.10.6**
    (`sha256:b332485d69219212e5e85e0324f22d47b3ef8577c060c0783dcee1cc0b373519`).
- Security contexts instead of `{}`:
  - web and admin client: uid/gid 101 (`nginx`), `runAsNonRoot`, read-only
    root filesystem, all capabilities dropped, no privilege escalation,
    seccomp `RuntimeDefault`. nginx runs with a chart-rendered unprivileged
    `nginx.conf` on port 8080 and `config.json` is mounted from the
    ConfigMap; `/tmp` and `/var/cache/nginx` are emptyDirs.
  - server: read-only root filesystem (`/tmp` and `/var/www/html` are
    emptyDirs), all capabilities dropped except `NET_BIND_SERVICE`, no
    privilege escalation, seccomp `RuntimeDefault`. It still runs as uid 0:
    the upstream image keeps its code and settings under `/root` (mode 0700)
    and binds port 80, so it cannot run as another user.
- ServiceAccount tokens are no longer mounted (`automountServiceAccountToken:
  false` on the ServiceAccounts and the pods; `<component>.serviceAccount.automountServiceAccountToken`).
- NetworkPolicies, on by default (`networkPolicy.*`): ingress only from the
  ingress controller's namespace(s) (`traefik` by default) and this release;
  no egress for the clients; the server reaches DNS, the database port
  (5432), SMTP when email is configured, and HTTPS on public addresses
  (private ranges and the metadata endpoint excluded).
- `PSONO_ALLOWED_HOSTS` defaults to the hostname of `base_url` instead of
  `*` (`server.allowed_hosts` still overrides).
- Ingress TLS is on by default (`ingress.tls.enabled: true`), and an Ingress
  without TLS refuses to render unless `ingress.allowInsecure: true`.

### Added

- `values.schema.json`: unknown keys and malformed values are refused.
- `<component>.image.digest`, rendered as `repository:tag@digest`.
- `server.email_secret_name` is now wired: when set, the server reads
  `PSONO_EMAIL_FROM`, `_HOST`, `_PORT`, `_USE_TLS`, `_USE_SSL`,
  `_HOST_USER`, `_HOST_PASSWORD` and `_BACKEND` from that Secret (`from` and
  `host` required, the rest optional). Its default is now `""` (no email);
  before, the value was documented but every email variable was commented
  out of the template.
- `PSONO_WEB_CLIENT_URL` from `base_url` (required by the server since 5.0.12
  for registration and unregistration links).
- `server.startupProbe` (TCP, up to 10 minutes for the database migrations).
- `server.strategy`, default `Recreate`.
- `ingress.tls.clusterIssuer` (adds `cert-manager.io/cluster-issuer`),
  `ingress.allowInsecure`.
- `webclient.containerPort`, `adminClient.containerPort` (8080) and
  `webclient.disableServiceWorker` (the image's
  `PSONO_SERVICE_WORKER_DISABLE`, which only its own start script read).
- `artifacthub.io/images` annotation with the default images and digests.

### Changed

- Server liveness/readiness probes are TCP checks instead of `httpGet
  /healthcheck/`. Psono throttles `/healthcheck/` to 61 requests an hour per
  client IP, so kubelet probes (all from the node IP) got 429 and the pod
  flapped NotReady; and with `allowed_hosts` narrowed, Django rejects the
  pod-IP Host header of an HTTP probe.
- The web and admin client containers start `nginx` directly instead of the
  image's `/root/cmd.sh`, and listen on 8080 inside the pod. The Service
  ports (10101, 10102) and names are unchanged.
- The `PSONO_WEBCLIENT_CONFIG_JSON` / `PSONO_PORTAL_CONFIG_JSON` env vars are
  gone; the same JSON is mounted as `config.json`.
- `kubeVersion` raised from `>=1.20.0-0` to `>=1.29.0-0`.
- An Ingress now requires `base_url` (rendering fails without it).

### Upgrading from 1.x

1. **Back up the database first.** The server runs `manage.py migrate` every
   time it starts, so the first 7.5.12 pod migrates your 5.0.0 schema
   forward (Django 4 to 5.2, and Psono's own migrations, including the
   hashing-parameter upgrade finalized in 7.5.0). Rolling back means
   restoring that backup: running 5.0.0 against the migrated schema is not
   supported. Take a `pg_dump -Fc` (or a CloudNativePG/managed snapshot) and
   check you can read it.
2. **PostgreSQL 14 or newer.** Server 7.x runs Django 5.2, which refuses
   older PostgreSQL versions. Upgrade the database first if it is on 13 or
   below.
3. **Upgrade server and clients together** (the chart does). Server 7.5
   finalizes a hashing-parameter upgrade that web client 4.9 and admin
   client 1.10 handle; older clients are not tested against it.
4. **The first start can take minutes.** The startup probe allows 10 minutes
   for the migrations; raise `server.startupProbe.failureThreshold` for a
   very large database. With `Recreate`, the old server pod stops before the
   new one migrates, so expect a short outage. If your upgrade tool refuses
   the strategy change, delete the `<release>-server` Deployment and upgrade
   again (it holds no data).
5. **Check the new defaults against your install:**
   - TLS: an Ingress now carries a `tls:` block for the `base_url` host. If
     you served plain HTTP on purpose (TLS terminated in front of the
     controller), set `ingress.tls.enabled=false` and
     `ingress.allowInsecure=true`.
   - NetworkPolicy: set `networkPolicy.ingress.controllerNamespaces` to
     your ingress controller's namespace (`kube-system` for k3s's Traefik,
     `ingress-nginx` for ingress-nginx). If the database listens on a port
     other than 5432, set `networkPolicy.egress.database.ports`. Add
     anything else the server talks to (Redis, LDAP, a fileserver) to
     `networkPolicy.egress.extra`. Or set `networkPolicy.enabled=false`.
   - Hostnames: the server now answers only for the `base_url` host. List
     every other hostname users reach it by in `server.allowed_hosts`.
   - Email: if `server.email_secret_name` was set in your values, it is now
     used, so that Secret must exist and carry at least `from` and `host`.
     If you wired SMTP through `server.extraSecretEnvironmentVars`, you can
     keep it or move to `server.email_secret_name`.
   - Security contexts: a namespace that enforces the Pod Security
     **restricted** level will not admit the server (it runs as uid 0); use
     **baseline** for the Psono namespace. If you overrode
     `*.securityContext`/`*.podSecurityContext`, your values replace the
     chart's keys one by one, so re-check them.
   - Images: if you override `*.image.tag`, also set `*.image.digest` (or
     `""` to pull by tag); a leftover digest wins over the tag.
   - Values: `values.schema.json` now rejects unknown keys; remove stale
     ones (e.g. `server.envFiles`).

## [1.2.0] - 2026-07-15

### Changed

- Default `ingress.ingressClassName` switched from `nginx` to `traefik`
  (the NGINX ingress controller is retired upstream).
- Ingress paths now use `pathType: Prefix` (`/server`, `/portal`, `/`)
  instead of the nginx-specific regex paths, and the hardcoded
  `nginx.ingress.kubernetes.io/rewrite-target` / `use-regex` annotations
  were removed. Other controllers can be used by overriding
  `ingress.ingressClassName` and adding controller-specific annotations
  via `ingress.annotations` (the server expects `/server` to be stripped
  from the request path).

### Added

- Traefik `StripPrefix` Middleware (`traefik.io/v1alpha1`) that strips
  `/server` before forwarding to the Psono server; rendered and attached
  to the Ingress automatically when `ingress.ingressClassName` is
  `traefik`.

## [1.1.0] - 2026-07-05

### Fixed

- `server.env`, `webclient.env`, `adminClient.env` and
  `server.extraSecretEnvironmentVars` rendered over-indented list items,
  producing invalid YAML that broke `helm template`/`helm install` as soon
  as any of them were set.
- Web client and admin client Deployments read `replicas`, `podAnnotations`,
  `podSecurityContext` and `securityContext` from the top-level values scope
  instead of their own section, so `webclient.replicas` & co. were silently
  ignored.
- Server Deployment read `imagePullSecrets` from the undefined
  `server.imagePullSecrets`; all Deployments now use the top-level
  `imagePullSecrets`, overridable per component
  (`server.imagePullSecrets`, `webclient.imagePullSecrets`,
  `adminClient.imagePullSecrets`).
- `PSONO_ALLOWED_DOMAINS` rendered Go slice syntax
  (`[example.com example.org]`) instead of a comma-separated list.
- `values.yaml` documented the database secret key as `user` while the
  templates read `username`.
- `NOTES.txt` referenced a nonexistent `webclient.backend_servers` value and
  always claimed no backend servers were configured; rewritten around the
  actual values.

### Added

- Server liveness/readiness probes against Psono's `/healthcheck/` endpoint,
  configurable via `server.livenessProbe` / `server.readinessProbe` (set to
  `null` to disable).
- `checksum/config` pod annotations on the web client and admin client so
  ConfigMap changes roll the Deployments.
- `ingress.tls.secretName` to override the TLS secret name (still defaults
  to the host derived from `base_url`).
- Missing values keys that templates already referenced:
  `webclient.service.type`, `adminClient.service.type`, and `resources`,
  `nodeSelector`, `tolerations`, `affinity`, `podAnnotations`,
  `podSecurityContext`, `securityContext` for webclient and adminClient.
- Chart `icon`.
- helm-unittest suite under `tests/` (31 tests; run with `helm unittest psono`
  or `make unittest`).

### Changed

- Web client and admin client ConfigMap options (`allow_custom_server`,
  `allow_registration`, `allow_lost_password`, `disable_download_bar`,
  `authentication_methods`) are now wired to the `webclient.*` values
  instead of being hardcoded.
- Ingress always renders `networking.k8s.io/v1` (the chart already requires
  Kubernetes >= 1.20); dropped the dead `extensions/v1beta1` branch. The
  admin client path is now registered before the web client catch-all.
- Server Deployment no longer overrides the container `command` (it
  duplicated the image default); the admin client container is named
  `admin-client` instead of the chart name.
- `ingress.annotations` default is a map (`{}`) instead of a list.

### Removed

- Unused `server.envFiles` value (never consumed by any template).

## [1.0.1] - 2026-05-23

### Changed

- Chart relocated from `ankra-io/infra-psono` (`helm/` directory) into the
  `ankra-charts` monorepo as `psono/`.
- `Chart.yaml` metadata refreshed: ankra-charts `home`/`sources`, maintainer,
  keywords, and `artifacthub.io/*` annotations including the new OCI publish
  coordinates (`oci://ghcr.io/ankraio/ankra-charts/psono`).
- Templates and `values.yaml` are byte-identical to the last published
  `psono-1.0.1.tgz` from `infra-psono`.

## [1.0.0] - 2024-11-04

### Added

- Server (`psono/psono-server:5.0.0`) Deployment, ServiceAccount, Service,
  ingress wiring, and full `PSONO_*` env var pass-through (debug, hosts,
  domains, registration, files, multi-factor, second factors, user search,
  matching username/email).
- Web client (`psono/psono-client:3.6.2`) Deployment, ServiceAccount,
  Service, ConfigMap with `backend_servers`, base URL, custom-server toggle,
  registration / lost-password / download-bar toggles, and
  `authentication_methods`.
- Optional admin client (`psono/psono-admin-client:1.7.12`) Deployment,
  ServiceAccount, Service and ConfigMap; routed under `/portal*` when
  ingress is enabled.
- Single shared ingress (`nginx` by default) that fronts the server under
  `/server/*`, web client under `/*`, and (when enabled) admin client under
  `/portal*`. Optional TLS toggle that derives the secret name from
  `base_url`.
- Secret references (Bring Your Own) for:
  - `server.secret_keys_secret_name` (`secret_key`, `activation_link_secret`,
    `db_secret`, `email_secret_salt`, `public_key`, `private_key`).
  - `server.database_secret_name` (`name`, `username`, `password`, `host`,
    `port`, `engine`).
  - `server.email_secret_name` (commented-out by default; uncomment in
    `server_deployment.yaml` to wire SMTP from a Secret).

## [0.2.0] - 2024-11-03

### Added

- Initial chart layout split into server / webclient / adminClient roles
  with shared `psono.*` template helpers.
