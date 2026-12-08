# checkov, hardened

[Checkov](https://github.com/bridgecrewio/checkov) 3.4.5 with the known-exploited and high-severity CVEs that the upstream image `bridgecrew/checkov` still carries removed. Anyone can use it: it pulls anonymously, needs no Ankra account, and runs exactly like the upstream image.

```sh
docker run --rm -v "$PWD:/src" share.ankra.cloud/library/checkov:3.4.5-ankra.6 -d /src
```

Pin the digest for a reproducible scan:

```
share.ankra.cloud/library/checkov:3.4.5-ankra.6@sha256:f3f2410616b53e4800458a7bbc4176dd1762d750eebc0bf02a74d2d412792291
```

Ankra Pipelines runs its own checkov scan step on this image.

## What differs from `bridgecrew/checkov:3.4.5`

| Change | Why |
|---|---|
| `openssh-client` removed | Carries CVE-2026-123158, which is on CISA's Known Exploited Vulnerabilities list and has no fixed Debian package. Checkov needs ssh only to download Terraform modules from `git@...` or `git::ssh://` sources; use the upstream image if you scan those. |
| Debian security updates applied (krb5, zstd, openssl, brotli) | The 3.4.5 base predates their fixes. |
| `urllib3` 2.8.0 and `setuptools` 80.10.2 | Fix the HIGH CVEs listed in [`requirements.txt`](requirements.txt), installed with `--require-hashes`. |
| helm 4.3.2 and kustomize 5.8.3 rebuilt on Go 1.27.4 | The bundled binaries were built with Go toolchains and `golang.org/x/net` versions that have known CVEs. Checkov 3.4.5 renders charts with helm v3 or v4. |

Checkov itself is unchanged. [`Dockerfile`](Dockerfile) is the whole diff, and every change in it is commented with the CVEs it closes.

## Platforms

`linux/amd64` is built here, scanned with Trivy and gated before it is published. `linux/arm64` is upstream's own arm64 image of the same release ([`arm64-image`](arm64-image)), pinned by digest: it has the Debian fixes but still carries `openssh-client`, because Ankra's CI cannot build arm64 yet.

## Verify it

```sh
crane manifest share.ankra.cloud/library/checkov:3.4.5-ankra.6   # an index with linux/amd64 and linux/arm64
trivy image --pkg-types os share.ankra.cloud/library/checkov:3.4.5-ankra.6
docker run --rm --platform linux/amd64 --entrypoint sh share.ankra.cloud/library/checkov:3.4.5-ankra.6 -c '! command -v ssh && checkov --version'
```

## Versions

Tags are `<checkov version>-ankra.<n>`, and `n` goes up whenever the image changes. A published tag is never overwritten: [`ci/version-bump-check.sh`](../../ci/version-bump-check.sh) refuses a change that would reuse one. The image is built, scanned and published by the `build-checkov-image`, `scan-checkov-image` and `distribute-checkov-image` stages of [`.ankra/pipeline.yaml`](../../.ankra/pipeline.yaml).

Upstream fix requested in [bridgecrewio/checkov#7915](https://github.com/bridgecrewio/checkov/issues/7915), with an `INSTALL_SSH` build arg proposed in [#7916](https://github.com/bridgecrewio/checkov/pull/7916).

## Licence

Checkov is Apache-2.0, © Bridgecrew / Palo Alto Networks; this image redistributes it unmodified, with its licence and notices as upstream ships them. The build files in this directory are Apache-2.0 like the rest of this repository.
