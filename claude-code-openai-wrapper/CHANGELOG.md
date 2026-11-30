# Changelog

All notable changes to the `claude-code-openai-wrapper` chart.

## 0.3.0 - 2026-11-30

### Security

- **`API_KEY` is required whenever the wrapper is reachable beyond its
  namespace**, not only behind an Ingress. Exposure now means any of: an
  Ingress, a `LoadBalancer` or `NodePort` Service,
  `networkPolicy.ingress.allowedNamespaces` naming another namespace,
  `networkPolicy.ingress.extra`, or no NetworkPolicy. Before, the check was
  skipped as soon as `secrets.existingSecret` or an ExternalSecret was used, so
  an Ingress could render with no key at all, and other namespaces could call
  `POST /v1/tools/config` (which switches Bash on) and `/v1/messages` without
  one. With an existing Secret or an ExternalSecret the Deployment now reads
  `API_KEY` through a `secretKeyRef` with `optional: false`, so a Secret
  without the key keeps the pod from starting; with inline secrets the render
  refuses. Waiver: `hardening.allowUnauthenticatedAccess` (the 0.2.x name
  `hardening.allowUnauthenticatedIngress` still works as an alias).
- **An Ingress without `ingress.tls` is refused** (the bearer token and every
  prompt would cross the network in clear text). Waiver:
  `hardening.allowIngressWithoutTls`, for TLS that ends at a load balancer in
  front of the ingress controller.
- Upstream v2.3.0 has no setting to switch off the tool endpoints, so the key
  is the only lock; the README now says so.

### Changed

- **`auth.method: session` is marked personal, single-user only** in the
  README, `values.yaml` and NOTES: a Claude Pro/Max subscription belongs to one
  person under Anthropic's consumer terms, and serving it to others as an API
  puts the account at risk. The render refuses session mode on a release
  reachable beyond its namespace unless `hardening.allowSessionModeExposure`
  is set. This rule runs even with `hardening.enabled=false`.
- NOTES now says whether `API_KEY` is enforced and why.
- The README example no longer shows a personal email address.

### Upgrading

- **Release reachable from another namespace, a LoadBalancer/NodePort Service
  or an Ingress, with `secrets.existingSecret` or an ExternalSecret:** add an
  `API_KEY` key to that Secret *before* upgrading (for example
  `openssl rand -hex 32`), and give every client the key as its bearer token
  (`api_key=` in the OpenAI SDK). Otherwise the new pod stays in
  `CreateContainerConfigError` while the old one keeps serving. If you accept
  an open API, set `hardening.allowUnauthenticatedAccess=true`.
- **Ingress without TLS:** add `ingress.tls`, or set
  `hardening.allowIngressWithoutTls=true` if TLS ends in front of the
  controller.
- **`auth.method: session` with `networkPolicy.ingress.allowedNamespaces`**
  (for example your own agent in a `hermes` namespace, as in the
  `claude-code-session` stack profile): if every caller is you, set
  `hardening.allowSessionModeExposure=true`; the `API_KEY` rule above applies
  too, so the agent needs the key. For anything shared, switch to
  `auth.method: api-key`.

## 0.2.0 - 2026-08-18

### Added

- **`auth.method: session`** - authenticate as a Claude Code **subscription**
  rather than a metered API key. Generate a token with `claude setup-token`
  and supply it as `CLAUDE_CODE_OAUTH_TOKEN` in the configured Secret; the
  chart sets upstream's `CLAUDE_AUTH_METHOD=cli`, which hands the whole
  question to the bundled Claude Code CLI. The render refuses the mode when no
  token is reachable, mirroring how `api-key` refuses without an
  `ANTHROPIC_API_KEY`, so a missing credential fails at install rather than on
  the first request.

## 0.1.0 - 2026-08-18

### Added

- Initial release, wrapping upstream v2.3.0.
- **Ankra-built image**: upstream publishes no container image and its own
  Dockerfile is a development setup (root, `--reload`). The chart pins
  `ghcr.io/ankraio/images/claude-code-openai-wrapper` by digest - multi-arch, non-root
  (uid 10001), dependencies from upstream's `poetry.lock` with hash
  verification, built in this repository from the pinned upstream tag.
- **Hardening guardrails** (`hardening.*`): digest pinning, no inline secrets,
  no privileged runtime, no wildcard CORS, NetworkPolicy required, metadata
  endpoint and cluster-internal egress excluded - each refusal carries a named
  waiver.
- **Ingress requires the wrapper's `API_KEY`** unless explicitly waived:
  `POST /v1/tools/config` can switch on Claude Code's Read/Write/Bash tools
  inside the pod, so an unauthenticated public endpoint is refused at render
  time.
- **Three Claude auth modes**: `api-key` (default), `bedrock` (including
  credential-less IRSA), `vertex`.
- Secrets via `secrets.existingSecret` or the External Secrets Operator;
  `/health` probes; default-deny NetworkPolicy with same-namespace ingress;
  strict `values.schema.json` (unknown keys are refused).
