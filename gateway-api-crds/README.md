# gateway-api-crds

The [Kubernetes Gateway API](https://gateway-api.sigs.k8s.io/) CRDs, standard channel, as a Helm chart. The chart version is the Gateway API release it carries.

Kubernetes ships none of these CRDs, and Gateway implementations expect them to be installed first. Ankra installs this chart ahead of Traefik on a cluster created with the Gateway API option.

## What it installs

| Object | Notes |
|---|---|
| `GatewayClass`, `Gateway`, `HTTPRoute`, `GRPCRoute`, `TLSRoute`, `TCPRoute`, `UDPRoute`, `ListenerSet`, `ReferenceGrant`, `BackendTLSPolicy` CRDs | Standard channel |
| `safe-upgrades.gateway.networking.k8s.io` ValidatingAdmissionPolicy and binding | Upstream's guard. It refuses experimental CRDs on top of standard ones, and any bundle older than v1.7.0 |

The files under `templates/` are upstream's `config/crd/standard` at the release tag, unchanged except for one added annotation (`helm.sh/resource-policy: keep`).

## Why not the `traefik-crds` chart

Helm stores the whole chart in its release Secret, including templates that values switch off. `traefik-crds` carries the Traefik, Traefik Hub, Knative and experimental Gateway API CRDs as well, and its release does not fit the 1 MiB Secret limit:

```
Secret "sh.helm.release.v1.gateway-api-crds.v1" is invalid: data: Too long: may not be more than 1048576 bytes
```

This chart's release Secret was about 540 KB at v1.5.1; v1.7.0's templates are 16% larger (TCPRoute and UDPRoute), so expect roughly 630 KB. `charts-gateway-api-crds-lint` installs it on a real cluster and fails if the Secret grows past 900 KB.

## Install

```bash
helm install gateway-api-crds oci://ghcr.io/ankraio/ankra-charts/gateway-api-crds --version 1.7.0 -n gateway-system --create-namespace
```

## Uninstalling keeps the CRDs

Every object carries `helm.sh/resource-policy: keep`. Deleting a CRD deletes every resource of that kind, so `helm uninstall` leaves them in place, along with every Gateway and route. Delete them by hand only if you mean to remove those too.

## Compatibility with Traefik

v1.7.0 changes no served or storage version of a CRD v1.5.1 already had, so a
controller built against an older Gateway API keeps reading the versions it
reads. Checked against the Traefik the Ankra platform deploys (chart 42.4.3,
Traefik v3.7.20, built on the Gateway API v1.6.3 client): it watches
`GatewayClass`, `Gateway`, `HTTPRoute`, `GRPCRoute`, `BackendTLSPolicy` and
`TLSRoute` at `v1` and `ReferenceGrant` at `v1beta1`, all served by v1.7.0.
The one exception is Traefik's experimental channel
(`providers.kubernetesGateway.experimentalChannel`), which watches `TCPRoute`
at `v1alpha2`; the standard channel serves `TCPRoute` only at `v1`, so
`TCPRoute`s through Traefik need a Traefik that reads `v1` (the platform does
not turn the experimental channel on).

Two upgrade notes from upstream: HTTPRoute and GRPCRoute rule `name`s must now
be unique within a route (an existing route with duplicates keeps working but
cannot be updated until they are renamed), and a later install of any bundle
older than v1.7.0 is refused by the admission policy.

## CRDs that already exist

An install fails closed if the CRDs are already on the cluster without Helm ownership, for example from a Traefik chart at 40.0.0 or older, which shipped Gateway API v1.4.0 in its own `crds/`. Helm reports the ownership conflict and changes nothing. The safe-upgrades policy would also refuse a later install of anything older than v1.7.0. A cluster that already carries the experimental `TCPRoute` or `UDPRoute` CRD from another source hits the same ownership conflict.

## Updating to a new Gateway API release

```bash
./scripts/sync-gateway-api-crds.sh v1.7.1
```

Then set `version` and `appVersion` in `Chart.yaml` to match, update `artifacthub.io/changes` and the CRD list above, and run `helm unittest gateway-api-crds`. Before moving the platform to it, check the served and storage versions against the Traefik the platform deploys (see above). The script refuses a file that carries Helm template syntax rather than rewriting a CRD schema.
