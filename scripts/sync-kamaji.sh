#!/usr/bin/env bash
# sync-kamaji.sh - Vendor the Kamaji Helm chart (charts/kamaji in clastix/kamaji)
# into kamaji/ from an upstream edge tag.
# Idempotent: re-running with the same tag produces no git diff.
#
# Usage:
#   ./scripts/sync-kamaji.sh 26.11.4-edge
#
# Upstream publishes only a floating 0.0.0+latest chart that follows master, and
# only weekly edge image tags, so the chart is pinned by vendoring it from a tag.
# Open-source Kamaji publishes only edge builds; Ankra pins a tested edge build
# by digest. Every file is copied verbatim, plus upstream's LICENSE and NOTICE,
# except:
#   Chart.yaml   version is the tag without -edge (plain semver, never a
#                prerelease), appVersion is the tag, the kamaji-etcd dependency
#                is dropped (Ankra renders its own etcd), the description and
#                an ankra.io/upstream-channel annotation say it is an edge
#                build, an artifacthub.io/images annotation names the
#                controller image by tag and digest (so Artifact Hub scans it
#                instead of the untagged konnectivity defaults it otherwise
#                picks out of the CRDs), and artifacthub.io/changes describes
#                Ankra's changes instead of upstream's "every push" line
#   Chart.lock   removed with the dependency
#   values.yaml  image.tag is the tag and image.digest the digest the tag
#                resolves to on Docker Hub now, so nothing floats;
#                image.pullPolicy is IfNotPresent; both containers drop ALL
#                capabilities, run non-root with the RuntimeDefault seccomp
#                profile, and the controller (whose only scratch path, /tmp,
#                is an emptyDir) gets a read-only root filesystem; the
#                controller's plain-text, unauthenticated metrics listener
#                binds to 127.0.0.1; the kamaji-etcd block is dropped;
#                defaultDatastoreName is ""; telemetry.disabled is true
#   templates/controller.yaml, templates/kubeconfiggenerator-deployment.yaml
#                the image reference appends @<image.digest> when it is set
#   README.md    a header saying where the chart came from, that it is an edge
#                build, and what Ankra changed
# kamaji/tests (Ankra's helm-unittest suite for these edits) survives the sync.
# An edit that no longer matches upstream fails the sync rather than being
# skipped: a changed chart shape needs a person to look at it. So does a tag
# whose digest cannot be resolved: the sync fails instead of pinning by tag.
#
# Tools required: bash, curl, python3 3.12+.
set -euo pipefail
IFS=$'\n\t'

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <kamaji edge tag, e.g. 26.11.4-edge>" >&2
  exit 1
fi

tag="$1"
if [[ ! "${tag}" =~ ^([0-9]+\.[0-9]+\.[0-9]+)-edge$ ]]; then
  echo "${tag} is not an edge tag of the form <year>.<month>.<n>-edge" >&2
  exit 1
fi
chart_version="${BASH_REMATCH[1]}"
repository="clastix/kamaji"
repository_root="$(cd "$(dirname "$0")/.." && pwd)"
target_directory="${repository_root}/kamaji"

scratch="$(mktemp -d)"
trap 'rm -rf "${scratch}"' EXIT

# GITHUB_TOKEN is optional; it spares CI the shared runner rate limit.
download_arguments=(-fsSL)
if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  download_arguments+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
fi
curl "${download_arguments[@]}" "https://api.github.com/repos/${repository}/tarball/${tag}" -o "${scratch}/kamaji.tar.gz"

# The digest the tag points at on Docker Hub right now: the multi-arch index,
# read from the registry's Docker-Content-Digest header (a HEAD request, which
# Docker Hub does not count against the pull rate limit).
image_repository="clastix/kamaji"
registry_token="$(curl -fsSL "https://auth.docker.io/token?service=registry.docker.io&scope=repository:${image_repository}:pull" \
  | python3 -I -c 'import json, sys; print(json.load(sys.stdin)["token"])')"
image_digest="$(curl -fsSI \
  -H "Authorization: Bearer ${registry_token}" \
  -H "Accept: application/vnd.oci.image.index.v1+json" \
  -H "Accept: application/vnd.docker.distribution.manifest.list.v2+json" \
  -H "Accept: application/vnd.oci.image.manifest.v1+json" \
  -H "Accept: application/vnd.docker.distribution.manifest.v2+json" \
  "https://registry-1.docker.io/v2/${image_repository}/manifests/${tag}" \
  | tr -d '\r' | awk 'tolower($1) == "docker-content-digest:" { print $2 }')"
if [[ ! "${image_digest}" =~ ^sha256:[0-9a-f]{64}$ ]]; then
  echo "could not resolve the digest of docker.io/${image_repository}:${tag} (got '${image_digest}'); refusing to pin by tag" >&2
  exit 1
fi

# kamaji/tests is Ankra's helm-unittest suite for the edits below, not
# upstream's: keep it across the re-vendor.
if [[ -d "${target_directory}/tests" ]]; then
  cp -R "${target_directory}/tests" "${scratch}/tests"
fi
rm -rf "${target_directory}"
mkdir -p "${target_directory}"
if [[ -d "${scratch}/tests" ]]; then
  cp -R "${scratch}/tests" "${target_directory}/tests"
fi

python3 -I - "${scratch}/kamaji.tar.gz" "${target_directory}" "${tag}" "${chart_version}" "${repository}" "${image_digest}" <<'VENDOR'
import pathlib
import re
import sys
import tarfile

archive_path, target, tag, chart_version, repository, image_digest = sys.argv[1:7]
target = pathlib.Path(target)

with tarfile.open(archive_path, "r:gz") as archive:
    members = archive.getmembers()
    top = members[0].name.split("/", 1)[0]
    commit = top.rsplit("-", 1)[-1]
    chart_prefix = f"{top}/charts/kamaji/"
    wanted = {f"{top}/LICENSE": "LICENSE", f"{top}/NOTICE": "NOTICE"}
    copied = 0
    for member in members:
        if member.name.startswith(chart_prefix):
            relative = member.name[len(chart_prefix):]
        elif member.name in wanted:
            relative = wanted[member.name]
        else:
            continue
        if member.isdir():
            continue
        if not member.isfile():
            raise SystemExit(f"{member.name} is not a regular file; refusing to vendor it")
        destination = target / relative
        if target.resolve() not in destination.resolve().parents:
            raise SystemExit(f"{member.name} would land outside {target}")
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_bytes(archive.extractfile(member).read())
        copied += 1
if copied == 0:
    raise SystemExit(f"no charts/kamaji in {repository}@{tag}")


def replace_once(text, pattern, replacement, what):
    updated, count = re.subn(pattern, replacement, text, count=1, flags=re.MULTILINE)
    if count != 1:
        raise SystemExit(f"{what}: upstream no longer matches {pattern!r}")
    return updated


def drop_block(lines, key, what):
    """Drop a top-level key, its indented body and the comments right above it."""
    try:
        start = lines.index(f"{key}:\n")
    except ValueError:
        raise SystemExit(f"{what}: upstream has no top-level {key}")
    end = start + 1
    while end < len(lines) and (lines[end].startswith((" ", "-")) or lines[end].strip() == ""):
        end += 1
    while end > start + 1 and lines[end - 1].strip() == "":
        end -= 1
    while start > 0 and lines[start - 1].startswith("#"):
        start -= 1
    if end < len(lines) and lines[end].strip() == "" and start > 0 and lines[start - 1].strip() == "":
        end += 1
    return lines[:start] + lines[end:]


chart_path = target / "Chart.yaml"
chart = chart_path.read_text(encoding="utf-8")
chart = replace_once(chart, r"^version: .*$", f"version: {chart_version}", "Chart.yaml version")
chart = replace_once(chart, r"^appVersion: .*$", f'appVersion: "{tag}"', "Chart.yaml appVersion")
chart_lines = chart.splitlines(keepends=True)
chart_lines = drop_block(chart_lines, "dependencies", "Chart.yaml dependencies")
chart = "".join(chart_lines)
if "kamaji-etcd" in chart:
    raise SystemExit("Chart.yaml still names kamaji-etcd after the dependency was dropped")
if "artifacthub.io/images" in chart:
    raise SystemExit("Chart.yaml upstream now declares artifacthub.io/images; reconcile it with the one added here")
chart = replace_once(
    chart,
    r"^description: .*$",
    "description: \"Kamaji is the Hosted Control Plane Manager for Kubernetes. "
    f"Edge build {tag} - open-source Kamaji publishes only edge builds, and Ankra "
    "pins a tested edge build by digest.\"",
    "Chart.yaml description",
)
images_annotation = (
    "  ankra.io/upstream-channel: edge\n"
    "  artifacthub.io/images: |\n"
    "    - name: kamaji\n"
    f"      image: docker.io/clastix/kamaji:{tag}@{image_digest}\n"
    "      platforms:\n"
    "        - linux/amd64\n"
    "        - linux/arm64\n"
)
chart = replace_once(chart, r"^annotations:\n", "annotations:\n" + images_annotation, "Chart.yaml annotations")
changes_annotation = (
    "  artifacthub.io/changes: |\n"
    "    - kind: changed\n"
    f"      description: Vendored from clastix/kamaji charts/kamaji at the edge tag {tag}; the controller image is pinned by digest and pulled IfNotPresent.\n"
    "    - kind: security\n"
    "      description: Containers drop all capabilities and run non-root with the RuntimeDefault seccomp profile; the controller has a read-only root filesystem and its unauthenticated metrics listener binds to 127.0.0.1.\n"
    "    - kind: removed\n"
    "      description: The kamaji-etcd subchart, the default datastore and telemetry are removed or off.\n"
)
chart = replace_once(
    chart,
    r"^  artifacthub\.io/changes: \|\n(?:    .*\n)+",
    changes_annotation,
    "Chart.yaml artifacthub.io/changes",
)
chart_path.write_text(chart, encoding="utf-8")
(target / "Chart.lock").unlink(missing_ok=True)

values_path = target / "values.yaml"
values = values_path.read_text(encoding="utf-8")
values = replace_once(values, r"^(image:\n(?:  .*\n|\s*\n)*?  tag:).*$", rf'\g<1> "{tag}"', "values.yaml image.tag")
values = replace_once(
    values,
    r"^(image:\n(?:  .*\n|\s*\n)*?  tag: .*\n)",
    r"\g<1>"
    "  # -- Digest the tag resolved to when Ankra vendored this chart. When set, the image\n"
    "  # reference is `repository:tag@digest`, so a re-pushed edge tag cannot change what runs.\n"
    f'  digest: "{image_digest}"\n',
    "values.yaml image.digest",
)
values = replace_once(values, r"^(image:\n(?:  .*\n|\s*\n)*?  pullPolicy:) Always$", r"\g<1> IfNotPresent", "values.yaml image.pullPolicy")
values = replace_once(
    values,
    r'^# -- The address the metric endpoint binds to\. \(default ":8080"\)\nmetricsBindAddress: ":8080"$',
    "# -- The address the metric endpoint binds to. Upstream's default is \":8080\": plain HTTP\n"
    "# with no authentication, reachable by every pod in the cluster. Ankra binds it to the\n"
    "# loopback address. To scrape it, set \":8080\" and add \"--metrics-secure\" to extraArgs:\n"
    "# the endpoint is then HTTPS and needs a bearer token allowed by the kamaji-metrics-reader\n"
    "# ClusterRole (the bundled ServiceMonitor scrapes plain HTTP and does not do that).\n"
    'metricsBindAddress: "127.0.0.1:8080"',
    "values.yaml metricsBindAddress",
)
values = replace_once(
    values,
    r"^(podSecurityContext:\n  runAsNonRoot: true\n)",
    r"\g<1>  seccompProfile:\n    type: RuntimeDefault\n",
    "values.yaml podSecurityContext",
)
values = replace_once(
    values,
    r"^securityContext:\n  allowPrivilegeEscalation: false\n(?:  # .*\n)+",
    "securityContext:\n"
    "  allowPrivilegeEscalation: false\n"
    "  capabilities:\n"
    "    drop:\n"
    "    - ALL\n"
    "  # The controller writes only under /tmp, an emptyDir.\n"
    "  readOnlyRootFilesystem: true\n"
    "  # The image runs as uid 65532 (ko's nonroot user).\n"
    "  runAsNonRoot: true\n"
    "  seccompProfile:\n"
    "    type: RuntimeDefault\n",
    "values.yaml securityContext",
)
values = replace_once(
    values,
    r"^(  podSecurityContext:\n    runAsNonRoot: true\n)",
    r"\g<1>    seccompProfile:\n      type: RuntimeDefault\n",
    "values.yaml kubeconfigGenerator.podSecurityContext",
)
values = replace_once(
    values,
    r"^  securityContext:\n    allowPrivilegeEscalation: false\n(?:    # .*\n)+",
    "  securityContext:\n"
    "    allowPrivilegeEscalation: false\n"
    "    capabilities:\n"
    "      drop:\n"
    "      - ALL\n"
    "    # Not read-only: this Deployment mounts no writable scratch volume.\n"
    "    runAsNonRoot: true\n"
    "    seccompProfile:\n"
    "      type: RuntimeDefault\n",
    "values.yaml kubeconfigGenerator.securityContext",
)
values = replace_once(values, r"^defaultDatastoreName: .*$", 'defaultDatastoreName: ""', "values.yaml defaultDatastoreName")
values = replace_once(values, r"^(telemetry:\n  disabled:) false$", r"\g<1> true", "values.yaml telemetry.disabled")
values_lines = values.splitlines(keepends=True)
values_lines = drop_block(values_lines, "kamaji-etcd", "values.yaml kamaji-etcd")
values = "".join(values_lines)
if re.search(r"^kamaji-etcd:", values, flags=re.MULTILINE):
    raise SystemExit("values.yaml still carries a kamaji-etcd block")
values_path.write_text(values, encoding="utf-8")

image_reference = '"{{ .Values.image.repository }}:{{ .Values.image.tag | default .Chart.AppVersion }}"'
pinned_reference = (
    '"{{ .Values.image.repository }}:{{ .Values.image.tag | default .Chart.AppVersion }}'
    '{{ with .Values.image.digest }}@{{ . }}{{ end }}"'
)
for template in ("controller.yaml", "kubeconfiggenerator-deployment.yaml"):
    template_path = target / "templates" / template
    text = template_path.read_text(encoding="utf-8")
    text = replace_once(text, r"image: " + re.escape(image_reference), "image: " + pinned_reference.replace("\\", "\\\\"), f"templates/{template} image")
    template_path.write_text(text, encoding="utf-8")

readme_path = target / "README.md"
header = (
    f"> **Vendored by Ankra** from [`{repository}`](https://github.com/{repository}) "
    f"`charts/kamaji` at tag `{tag}` (commit `{commit}`), Apache-2.0 (see [LICENSE](LICENSE) and [NOTICE](NOTICE)).\n"
    f"> Chart version `{chart_version}`, image `docker.io/clastix/kamaji:{tag}` pinned by digest `{image_digest}`.\n>\n"
    "> **This is an edge build.** Open-source Kamaji publishes only edge builds, which upstream labels as intended for "
    "testing and evaluation; version-pinned stable releases are sold on subscription by CLASTIX. Every version of this "
    "chart is therefore an edge build. Ankra's support stance: Ankra pins a tested edge build by digest, moves to a newer "
    "one deliberately after testing it (never automatically), and supports the edge build it ships; upstream support for "
    "edge builds is community best effort, and upstream marks a release \"not recommended\" when a bug is found after "
    "it ships.\n>\n"
    "> Ankra's changes to the upstream chart: the `kamaji-etcd` subchart is removed and `defaultDatastoreName` defaults to `\"\"`, "
    "telemetry is off, the image is pinned by digest and pulled `IfNotPresent`, both containers drop all capabilities and run "
    "non-root with the `RuntimeDefault` seccomp profile, the controller has a read-only root filesystem, its plain-text "
    "metrics listener binds to `127.0.0.1:8080` (set `metricsBindAddress: \":8080\"` and `extraArgs: [--metrics-secure]` to "
    "scrape it over authenticated HTTPS), and `artifacthub.io/images` names the controller image. "
    "Re-vendor with `scripts/sync-kamaji.sh <tag>`; the upstream text below is unchanged.\n\n"
)
readme_path.write_text(header + readme_path.read_text(encoding="utf-8"), encoding="utf-8")

print(f"vendored {copied} files from {repository}@{tag} (commit {commit}) into kamaji/ as chart {chart_version}")
VENDOR
