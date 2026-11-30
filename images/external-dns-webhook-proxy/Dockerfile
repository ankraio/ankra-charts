# ghcr.io/ankraio/images/external-dns-webhook-proxy
#
# A loopback-only reverse proxy that runs as a sidecar next to external-dns
# and holds the credential-bearing webhook provider URL, so external-dns is
# configured with http://127.0.0.1:8888 instead. external-dns v0.21.0-v0.23.0
# prints --webhook-provider-url unmasked in its INFO config dump on every
# start, before --log-level takes effect; see README.md.
#
# image-version: v0.2.1
# The published tag is read from the line above by the build workflow. Bump it
# with every change to this directory: consumers pin the tag AND the digest.

# --platform=$BUILDPLATFORM keeps the compiler and the tests on the builder's
# own architecture; the binary is cross-compiled for $TARGETARCH.
#
# The toolchain is pinned to a patch release (and the image by digest): the Go
# standard library is linked into the binary, so its CVEs are this image's
# CVEs. v0.2.0 was built with Go 1.26.8 and carried four HIGH stdlib findings
# fixed in 1.26.9 and 1.26.10; v0.2.1 is the same code built with 1.26.11.
# go.mod's toolchain line names the same release.
FROM --platform=$BUILDPLATFORM golang:1.26.11-alpine3.24@sha256:ecb67f987aa1a57794c91d19ade7ae0209f2f0f5496aaef9e6ae85ddf92d02ab AS build

ARG TARGETOS
ARG TARGETARCH

WORKDIR /src
COPY go.mod ./
COPY *.go ./

# The tests are the contract that the credential never reaches a log line or
# a redirect, so an image that breaks it never ships.
RUN CGO_ENABLED=0 go vet ./... \
    && CGO_ENABLED=0 go test -count=1 ./...

RUN CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} \
    go build -trimpath -ldflags="-s -w" -o /out/external-dns-webhook-proxy .

# distroless static: no shell, no package manager, CA certificates included,
# uid 65532. The rendered pod runs it as 65534 with a read-only root
# filesystem, which needs nothing from the image either.
FROM gcr.io/distroless/static-debian12:nonroot@sha256:afa5c872c891853ca7fcf1f12c3edb23f7eeef36189728842dd51042ff57f7ab

LABEL org.opencontainers.image.source="https://github.com/ankraio/ankra-charts" \
      org.opencontainers.image.description="Loopback reverse proxy that keeps a credential-bearing external-dns webhook URL out of external-dns's configuration and logs" \
      org.opencontainers.image.licenses="Apache-2.0"

COPY --from=build /out/external-dns-webhook-proxy /external-dns-webhook-proxy

USER 65532:65532
ENTRYPOINT ["/external-dns-webhook-proxy"]
