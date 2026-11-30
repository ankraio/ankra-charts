# Changelog

All notable changes to the `isms-builder` chart.

## 0.2.0 - 2026-11-30

### Security

- **Upstream 1.40.2 -> 1.84.0**, pinned by digest
  (`sha256:fc29fb07...`). Upstream's security changes in that range include:
  the server refuses to start with a `JWT_SECRET` shorter than 32 characters
  or one that looks like a placeholder (GHSA-vwc3-4j58-wrxc), one session per
  account, a timing-safe login (GHSA-8w4w-fqgh-c4fq), stored-XSS fixes in
  the UI (GHSA-m8g6-pq5j-2r9r), brute-force protection on `POST /login`, SMTP
  and WebDAV credentials no longer returned by `GET /admin/org-settings`, and
  the publicly documented demo passwords are refused once an instance is
  switched to production.
- **An Ingress without TLS is refused.** A fresh installation answers to
  upstream's public demo accounts (`admin`/`adminpass`, plus `alice`, `bob`,
  `carla`, `dana`) until someone changes them, and upstream has no setting to
  seed a different initial password - so the chart cannot remove the default
  credential, only stop it travelling in clear text. `ingress.enabled=true`
  now needs an `ingress.tls` entry; waiver `hardening.allowIngressWithoutTls`
  for TLS that ends in front of the Ingress controller.
- The release notes now list every seeded account and the way to switch the
  instance to production (Administration -> Maintenance -> Demo reset on the
  json backend), plus the `scripts/set-password.js` recovery path.

### Changed

- `TRUST_PROXY` defaults to `1` when `ingress.enabled=true` and
  `server.trustProxy` is empty, so the app sees real client addresses and
  marks the session cookie `Secure` (and sends HSTS) behind a TLS Ingress.
  An explicit `server.trustProxy` still wins.
- The container command copies upstream's demo bundles into an empty data
  volume before starting the server, as upstream's entrypoint does (never over
  existing bundles); without them the first-login "choose a demo language or
  start empty" dialog failed. The pod still never runs as root.

### Added

- `storage.database.sslCaFile` (`DB_SSL_CA`) and
  `storage.database.sslRejectUnauthorized` (`DB_SSL_REJECT_UNAUTHORIZED`).
- An inline `secrets.JWT_SECRET` shorter than 32 characters fails the render
  instead of a crash-looping pod.

### Upgrading

- **`JWT_SECRET` must be at least 32 characters.** A shorter value in your
  Secret makes the 1.84 server exit at start-up. Rotate it first
  (`openssl rand -hex 32`); every user logs in again after the upgrade anyway.
- **`storage.database.ssl: true` now verifies the database certificate on
  postgres too.** For a self-signed or private CA (CloudNativePG's
  `<cluster>-ca` Secret, for example) mount the CA and set
  `storage.database.sslCaFile` - see `values-examples/production.yaml` - or,
  knowingly, `storage.database.sslRejectUnauthorized: false`.
- **An Ingress without `ingress.tls` no longer renders.** Add TLS, or set
  `hardening.allowIngressWithoutTls: true` if it ends in front of the
  controller.
- **Demo passwords stop working once the instance is in production.** An
  account that still has its demo password is locked out; recover with
  `node scripts/set-password.js <user>` in the pod, then restart it.

## 0.1.0 - 2026-08-31

### Added

- Initial release, wrapping upstream 1.40.2. Upstream publishes a multi-arch
  container image (`ghcr.io/coolstartnow/isms-builder`) but no Helm chart, so
  this chart provides the Kubernetes packaging.
- **Non-root runtime**: the image's entrypoint starts as root to chown a
  docker-compose bind mount; the chart bypasses it (`command: node
  server/index.js`) and runs as the image's fixed `isms` user (uid 100) with
  `fsGroup` ownership of the data volume, a read-only root filesystem and no
  capabilities - the defaults satisfy the PodSecurity `restricted` profile.
- **Persistence**: a PersistentVolumeClaim at `/app/data` holds the JSON
  stores, the sqlite database and every uploaded file; kept on uninstall by
  default (`persistence.retain`).
- **Storage backends**: `json` (default), `sqlite`, `postgres`, `mariadb`;
  the SQL backends refuse to render without `storage.database.host` and a
  `DB_PASS` source.
- **Managed secrets**: `JWT_SECRET` required at render time via
  `secrets.existingSecret`, an ExternalSecret, or a waived inline value;
  optional SMTP delivery with `SMTP_PASS` from the same Secret.
- **Hardening guardrails** (`hardening.*`): digest pinning, no inline
  secrets, no privileged runtime, NetworkPolicy required - each refusal
  carries a named waiver. `replicaCount` is fixed at 1 because uploads and
  the file backends are per-pod state on one ReadWriteOnce volume.
- **NetworkPolicy**: default same-namespace-only, in both directions, plus
  DNS; `egress.extra` opens SMTP or an out-of-namespace database
  deliberately.
