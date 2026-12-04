# Changelog

All notable changes to the `hermes-agent` chart.

## 0.5.0 - 2026-12-04

### Upgrading

- **The API server key may change.** If the Secret holds an `API_SERVER_KEY` of
  at least 16 characters, that is now the key callers must use. An install whose
  `/opt/data/.env` held a generated key answered only to that one until now, so
  a client set up with the generated key needs the Secret's key instead.
- **Edits made inside the pod survive a plain restart.** `config.yaml` is written
  when what Helm renders has changed, not on every pod start. Set
  `bootstrap.resetOnRestart=true` to keep the 0.4.0 behaviour. The upgrade itself
  writes the file once.
- **The pod needs two more capabilities**, `FOWNER` and `KILL`. The PodSecurity
  `baseline` profile allows both, but an admission policy with a list of its own
  has to allow them. If you set `securityContext.capabilities.add` yourself, add
  them there.
- **Feishu/Lark, QQ Bot, DingTalk, Weixin and WeCom** left Hermes itself and are
  plugins to install once; see "Messaging platforms that are plugins" in the
  README.
- **The ByteRover and RetainDB memory providers** were removed upstream.

### Changed

- **Hermes v0.23.6** (from v0.23.5), pinned by its multi-arch index digest
  (`sha256:0baca7f8...`).
- **The Camofox sidecar works without setting a digest**: `camofox.image.digest`
  pins the published v1.19.0 build (`sha256:6fa59412...`).
- **The CDP sidecar is re-pinned by the daily upstream sync**, and moves to
  Chromium 159.0.8154.59 (`sha256:61b560ce...`).

### Fixed

- **A generated `API_SERVER_KEY` no longer overrides the Secret's.** When the
  image starts without a key it writes a generated one to `/opt/data/.env`, and
  Hermes loads that file over the pod's environment, so a key added to the Secret
  later never took effect. The init container now removes it from `.env` once the
  pod has a key of its own.
- **Config migrations run once.** Every pod start replaced `config.yaml`, schema
  version included, so Hermes migrated it from scratch each time.
- **A restarted pod gets its gateway back.** Without `CAP_FOWNER` the image could
  not prepare the gateway's service directory, and a restarted pod could sit
  without a gateway until the startup probe gave up after ten minutes.
- **The agent stops when asked.** Without `CAP_KILL` the supervisor could not
  signal it, so every shutdown took the full 120 seconds and ended in `SIGKILL`.

## 0.4.0 - 2026-11-30

### Changed

- **Hermes v0.23.5** (from v2026.8.27), pinned by its multi-arch index digest
  (`sha256:bc79a80f...`, amd64 and arm64). Upstream moved from CalVer tags to
  semver after v2026.9.24. What that means for the chart:
  - The image ships its own Chromium (v0.22) and the old `browser_*` tools and
    agent-browser are gone (v0.23); browser automation runs on `browser_exec`.
    The chart sets `config.values.browser.chromium_args: [--no-sandbox]`,
    because Hermes adds that flag itself only as root or under Docker and the
    bundled Chromium cannot use its sandbox in this pod.
  - The optional `browser.cdp` sidecar is now wired with `BROWSER_CDP_URL`; the
    agent no longer probes `127.0.0.1:9222` on its own.
  - The image installs catalog "default" plugins and on-demand dependencies at
    boot (v0.22). The chart keeps that off, as earlier images did, with
    `HERMES_DISABLE_LAZY_INSTALLS=1`; `lazyInstalls.enabled=true` allows it, and
    so does `camofox.enabled`, because Camofox support is now a catalog plugin.
  - `security.tirith_*` was removed upstream (v0.22) and is gone from the
    defaults; `HERMES_HUMAN_DELAY_MODE` is no longer read and is gone from
    `env`.
  - The `apiServer` startup probe allows ten minutes instead of five.
- **`mcp.servers` now reaches Hermes.** It is merged into `config.yaml` as
  `mcp_servers`, the only place Hermes reads MCP servers. Chart 0.3.x wrote an
  `mcp.json` into `HERMES_HOME`, which Hermes never read, so servers declared
  there did not load. `bootstrap.mcpKey` is kept but ignored. With
  `config.raw`, declare `mcp_servers` in the raw config; combining it with
  `mcp.servers` is refused.
- **Browser sidecar image refreshed** to `chromedp/headless-shell:stable` at
  Chromium 159.0.8154.34 (index digest `sha256:5bb2432d...`), from a digest
  frozen since 2026-08-18.
- **Camofox targets upstream v1.19.0**, the first release that builds for amd64
  and arm64 and runs as a non-root user. `camofox.securityContext` now runs it
  as uid 1000, group 0, and running it as root is refused under hardening. No
  Ankra build of the image has been published yet, so `camofox.image.digest`
  stays empty and enabling the sidecar is still refused until one is pinned.

### Security

- **The bootstrap files are a Secret, not a ConfigMap.** `config.yaml` and
  `SOUL.md` (including `config.raw` and `mcp.servers.*.headers`/`env`) were
  rendered into a ConfigMap readable by anyone with `get configmaps` in the
  namespace. They now ship in a Secret with the same name
  (`<fullname>-config`), mounted read-only at the same path; the init container
  copies the files into the volume owned by the agent user with mode `0600`.
  `bootstrap.existingSecret` supplies them from a Secret you manage;
  `bootstrap.existingConfigMap` still works. MCP entries can reference
  `${VAR}` from the pod environment so a token never has to be in values.
- **The RBAC guard refuses more than a literal `*`.** With `rbac.create=true`
  the render now refuses `secrets` (any verb), `pods/exec`, `pods/attach`,
  `pods/portforward`, `pods/ephemeralcontainers`, `serviceaccounts/token`,
  `nodes/proxy` and the `escalate`, `bind` and `impersonate` verbs (waiver
  `hardening.allowSensitiveRbac`), `rbac.clusterWide=true` (waiver
  `hardening.allowClusterWideRbac`), and resource wildcards such as `pods/*`
  (waiver `hardening.allowWildcardRbac`).
- **Packages fetched at pod start must be pinned.** `npm.packages` entries and
  MCP servers launched with `npx`, `bunx`, `pnpx` or `uvx` must name an exact
  version; `@latest`, ranges and bare names are refused (waiver
  `hardening.allowUnpinnedPackages`). The examples now pin
  `@playwright/mcp@0.0.86` and `camoufox@0.5.9`.
- **An Ingress without `ingress.tls` is refused** (waiver
  `hardening.allowIngressWithoutTls`).

### Removed

- **Operator mode.** It rendered `HermesTenant` objects for a controller that
  was never published, so nothing ever reconciled them, and the tenants'
  `chartValues` skipped every guardrail. Every install also put the
  `hermestenants.hermes.ai` CRD into the cluster. `operator.enabled=true` is
  now refused, `crds/` and `values-examples/operator.yaml` are gone. The other
  `operator.*` keys are still accepted and ignored, so 0.3.x values validate.

### Upgrading

- **The bootstrap ConfigMap becomes a Secret.** Helm deletes the
  `<fullname>-config` ConfigMap and creates a Secret of the same name; the pod
  rolls once. Nothing to do unless something else read that ConfigMap.
- **`mcp.servers` starts working.** Servers you declared in 0.3.x load for the
  first time on upgrade. Review them, and pin `npx`/`uvx` packages to exact
  versions or the render is refused.
- **`npm.packages`** must carry exact versions (`left-pad@1.3.0`).
- **`rbac.rules`** granting Secrets, exec/attach/port-forward, token minting,
  `nodes/proxy` or escalate/bind/impersonate, or `rbac.clusterWide=true`, need
  the matching waiver.
- **Ingress without TLS** needs `ingress.tls` or
  `hardening.allowIngressWithoutTls=true`.
- **Operator mode:** `operator.enabled=true` fails; install one release per
  agent. Helm never deletes CRDs, so `hermestenants.hermes.ai` stays where an
  earlier version installed it: `kubectl get hermestenants -A`, then
  `kubectl delete crd hermestenants.hermes.ai`.
- **Hermes itself:** v0.23.5 migrates `config.yaml` on first boot (for
  example it drops `security.tirith_*`). With `bootstrap.overwrite=true` (the
  default) the chart rewrites the file on every start, so keep Hermes-specific
  settings in `config.values`. Custom `config.values.browser` blocks must keep
  `chromium_args: [--no-sandbox]` or the bundled browser will not start.
  Hermes now caps `agent.max_turns` only when set; the chart's default of 90
  still applies.

## 0.3.1 - 2026-08-30

### Changed

- Hermes v2026.8.27 (from v2026.8.16), pinned by digest. Automated image
  sync (`charts-hermes-sync`, #19); no template or values changes.

## 0.3.0 - 2026-08-23

### Added

- **Several model endpoints at once.** `config.values.providers` declares named
  OpenAI-compatible endpoints, each with its own `key_env`; `model.provider`
  picks the main one by name, `/model` switches a session between them, and
  `config.values.fallback_providers` is the chain Hermes fails over to on
  429/5xx/401/404 without losing the conversation. Until now the chart modelled
  exactly one endpoint (`model.*` plus one `LM_BASE_URL`/`LM_API_KEY` pair), so
  holding a hosted API and an in-cluster gateway side by side meant editing
  `config.yaml` by hand on every switch. Both keys are typed in
  `values.schema.json`, documented in the README, and shown end to end in
  `values-examples/multi-provider.yaml` (Salad + the Claude Code wrapper).
  Hermes `v2026.8.16`, the pinned image, already reads both keys.

### Security

- An inline `api_key` on the main model, a named provider or a fallback entry is
  refused unless `hardening.allowInlineSecrets=true`, with the value path in
  the message - it would otherwise land in the rendered `config.yaml` as well as
  the release Secret.

### Fixed

- **A model endpoint the NetworkPolicy would drop is refused at render time.**
  `model.base_url`, a provider `api` or a fallback `base_url` on a `.svc`,
  `.cluster.local`, loopback or RFC1918 address now fails unless
  `networkPolicy.egress.extra` (or `tenantIsolation.additionalEgress`) carries
  a rule, the private ranges have been un-excluded, or the policy is off. The
  default egress excludes private networks, so such a deployment came up green
  and then had every model call dropped by its own policy - invisible on a CNI
  that does not enforce NetworkPolicy, fatal on one that does.
- A `key_env` that nothing in the release puts on the pod is refused when the
  Secret is chart-managed; a fallback entry missing `provider` or `model` is
  refused (Hermes silently skips it); `model.base_url` contradicting a named
  `model.provider` is refused.

## 0.2.0 - 2026-08-18

### Added

- **`camofox.enabled` runs the anti-detection browser as a sidecar.** Hermes
  routes every one of its browser tools through Camofox as soon as `CAMOFOX_URL`
  is set, in place of agent-browser and Browserbase, so this is the difference
  between a browser that announces itself as automation and one that does not.
  It runs as a second container rather than inside the agent because Camoufox
  needs GTK3, Mesa and Xvfb that the agent image does not ship - same pod, so the
  agent reaches it on loopback with no NetworkPolicy rule and no Service. Point
  `camofox.url` at an external Camofox to use one you already run.

### Security

- The sidecar image must be digest-pinned: it renders every page the agent
  visits, so a moved tag is a code-execution change. Waiver:
  `hardening.allowMutableImageTag=true`.
- `camofox.securityContext` deliberately omits `runAsUser`, `runAsNonRoot` and
  `readOnlyRootFilesystem`. Upstream bakes the Camoufox bundle into
  `/root/.cache/camoufox` and sets no `USER`, and Firefox wants a writable
  profile directory, so pinning them unverified would ship a CrashLoopBackOff.
  They are left visible in values for whoever has exercised the image.

### Note

- `ghcr.io/ankraio/images/camofox-browser` is built by this repository from
  upstream's pinned tag (upstream publishes no image) and is **amd64 only** -
  the Camoufox binary architecture is a build argument there.

## 0.1.4 - 2026-08-18

### Added

- **A browser the agent can actually drive.** The image enables a `browser`
  toolset that attaches to a Chromium over the DevTools Protocol at
  `http://127.0.0.1:9222`, but ships no browser binary, so out of the box the
  toolset is enabled with nothing behind it. `browser.cdp.enabled=true` puts a
  digest-pinned headless Chromium in the pod on exactly that address - same
  network namespace, loopback only, unprivileged, non-root, read-only root,
  all capabilities dropped. Off by default: it is a second image and the widest
  attack surface an agent can be handed.
- **Declarative MCP servers.** `mcp.servers` renders `mcp.json` into the agent
  home through the same bootstrap path as `config.yaml` and `SOUL.md`, so a
  server is live on start instead of needing `hermes mcp add` inside the pod.
  The document is written in the exact shape the agent validates (`$schema`
  plus `mcpServers`, nothing else). This is the lane for browsers the built-in
  toolset cannot drive - Camoufox speaks Playwright rather than CDP, so it
  arrives as an MCP server; `values-examples/browser-stealth.yaml` wires both
  halves.

## 0.1.3 - 2026-08-17

### Added

- The data volume now ships `helm.sh/resource-policy: keep`, so `helm uninstall`
  leaves it behind instead of deleting the agent's memory, sessions and platform
  pairings. Set `persistence.keepOnUninstall=false` to go back to the old
  behaviour. Helm reads this annotation from the **stored release manifest**, so
  annotating a live PVC after the fact does nothing - it has to ship with the
  chart, which is how a real uninstall took a volume with it.

## 0.1.2 - 2026-08-17

### Fixed

- **The agent could not write its own state on a PersistentVolume.** 0.1.1 started
  and reported Ready, then failed with
  `PermissionError: [Errno 13] Permission denied: '/opt/data/gateway_state.json'`
  followed by `no such gateway 'default'`. Two causes, both only visible against
  a real PVC:
  - `HERMES_UID` silently does nothing when `readOnlyRootFilesystem: true`.
    Remapping the user means rewriting `/etc/passwd`, which the read-only root
    forbids, so the agent keeps the image's native uid/gid **10000** while
    `fsGroup: 1000` owned the volume. The chart now asks for 10000, making the
    remap a deliberate no-op rather than an accidental one, and keeps `fsGroup`
    in agreement.
  - `fsGroup` sets a volume's group but never its owner, and the image only
    chowns paths it creates, so a pre-existing volume root stays root-owned. The
    bootstrap init container now runs `chown -R "$HERMES_UID:$HERMES_GID"` on the
    data volume. It runs as root and does not go through the image entrypoint,
    so it is the right place for it.

Verified on a real cluster: pod Running, 0 restarts, gateway up, Telegram adapter
connected and command menu registered.

## 0.1.1 - 2026-08-17

### Fixed

- **0.1.0 could not start.** The image runs s6-overlay as PID 1 and its stage2
  bootstrap refuses a pinned non-root UID outright ("container started with
  --user 1000 (an arbitrary, non-hermes UID) ... the baked /opt/hermes install
  tree is intentionally root-owned and non-writable"). The hardened
  `podSecurityContext` from 0.1.0 therefore produced a CrashLoopBackOff on every
  install. The pod now enters as root and drops to `env.HERMES_UID` /
  `env.HERMES_GID` (1000 by default), which is the model the image supports.
- The root filesystem stays read-only: s6-overlay only needs a writable `/run`,
  which is now an emptyDir, with `S6_READ_ONLY_ROOT=1` telling it to expect that.
- `capabilities.drop: [ALL]` alone left the agent dead but *reported healthy*:
  without CHOWN/DAC_OVERRIDE/SETGID/SETUID, s6-overlay cannot chown its service
  directories or setuid into the hermes user, so `main-hermes` starts and
  immediately stops (`s6-applyuidgid: fatal: unable to set supplementary group
  list: Operation not permitted`) while s6 keeps PID 1 alive and Kubernetes
  still reports Ready with zero restarts. Those four capabilities are now added
  back; verified minimal against the image, and all four are permitted by the
  PodSecurity `baseline` profile. The hardening guard now rejects anything
  *beyond* that set rather than requiring an empty list.
- Pinning `podSecurityContext.runAsUser` or `securityContext.runAsUser` is now
  refused at render time with the reason, instead of failing in the pod. Setting
  `podSecurityContext.runAsNonRoot: true` is refused for the same reason.
- The runtime guard that used to assert `runAsNonRoot` now asserts what is
  actually meaningful for this image: `env.HERMES_UID` must be non-zero, so the
  agent cannot be left running as root.

### Changed

- The chart's namespace needs PodSecurity `baseline`, not `restricted`, because
  the container enters as root. `values-examples/` and the README say so.

### Added

- A kind smoke test in CI that installs the chart against the real image and
  waits for the pod to become Ready. 0.1.0 shipped because CI only ran
  `helm install --dry-run=server`, which never executes the image.

## 0.1.0 - 2026-08-16

Initial release. Hermes Agent `v2026.8.16`.

### Added

- Deployment, PVC, ConfigMap bootstrap, Secret, ExternalSecret, ServiceAccount,
  RBAC, Service, Ingress, Istio VirtualService, PodDisruptionBudget and
  NetworkPolicy templates, plus operator-ready `HermesTenant` custom resources.
- Image pinned by digest (`sha256:f8f548d8...`) alongside the readable tag, with
  `image.registry` for mirrors.
- NetworkPolicy on by default: ingress denied unless a Service is exposed, egress
  limited to DNS and public HTTPS with RFC1918, CGNAT, loopback and the
  `169.254.0.0/16` cloud metadata range excluded.
- Render-time guardrails for mutable image tags, inline API keys, privileged
  runtime settings, mounted ServiceAccount tokens, wildcard RBAC, wildcard CORS
  and unrestricted egress - each with a named `hardening.*` waiver.
- `values.schema.json` rejecting unknown top-level keys and malformed digests.
- `tcpSocket` liveness, readiness and startup probes when the API server
  listener is enabled.
- Ephemeral-storage requests and limits, and resource requests and limits on the
  init containers.
- `enableServiceLinks: false` so the namespace's Services are not injected into
  the agent's environment, and optional `hostUsers` passthrough.
- Opt-in npm package installs with `--ignore-scripts` and a configurable
  registry.
- helm-unittest suites (78 tests) and `values-examples/` overlays for minimal,
  production, air-gapped, multi-tenant and operator deployments.

### Notes

- Secrets are never passed through `tpl`; values are written verbatim.
- `config.values.security.tirith_fail_open` defaults to `false` (fail closed).
- ExternalSecret resources use `external-secrets.io/v1`.
