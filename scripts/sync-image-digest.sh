#!/usr/bin/env bash
#
# Resolve the container image digest a chart pins, and keep Chart.yaml in step.
#
# Charts in this repository pin `image.digest` so that a moved tag cannot change
# what runs. That pin has to be refreshed deliberately, which is what this does.
#
# Usage:
#   scripts/sync-image-digest.sh <chart> [tag|latest|check]
#
#   scripts/sync-image-digest.sh hermes-agent          # re-resolve the pinned tag
#   scripts/sync-image-digest.sh hermes-agent latest   # move to the newest tag
#   scripts/sync-image-digest.sh hermes-agent v2026.8.16
#   scripts/sync-image-digest.sh hermes-agent check    # report only, never write
#
#   # A sidecar's image instead of the chart's own: the values path that holds it.
#   IMAGE_PATH=browser.cdp.image scripts/sync-image-digest.sh hermes-agent
#   IMAGE_PATH=camofox.image scripts/sync-image-digest.sh hermes-agent v1.20.0
#
# With IMAGE_PATH set, only that block of values.yaml changes (appVersion and the
# artifacthub.io/images annotation describe the chart's own image), and the
# pinned tag may be a channel (`stable`): re-resolving it is how it moves.
#
# Exit codes:
#   0  no change, or the digest was refreshed for the same tag
#   1  error
#   2  the pinned tag changed - the appVersion moved, so review before merging
#
# Only anonymous pulls from Docker Hub and GHCR are supported; both are enough
# for the public images these charts reference.
#
# Picking "the newest tag" (latest, check): the registry's version-like tags
# alone cannot say which release is current once upstream changes numbering
# scheme. NousResearch/hermes-agent tagged v2026.4.3 ... v2026.9.24 (CalVer)
# and then moved to v0.21.6 ... v0.23.5 (SemVer, 2026-11-28); `sort -V` ranks
# every v2026.* above v0.23.5, so the bot could never offer a newer hermes. So:
#   1. When the upstream GitHub repository is known (UPSTREAM_REPOSITORY, else
#      the first github.com entry in Chart.yaml `sources:` that is not this
#      repository; a sidecar has only UPSTREAM_REPOSITORY) and its releases/latest tag is in the registry, that tag -
#      or its highest -ankra.N rebuild when the registry has one.
#   2. Otherwise only tags in the same scheme as that release count - CalVer
#      (a major of 2000 or more) or not - and the highest of those wins.
#   3. With no release to go by and both schemes in the registry, refuse to
#      guess: pass a tag explicitly.
# Any tag, picked or passed in, must match VERSION_TAG_PATTERN before it is
# written anywhere (it reaches sed in ci/sync.sh). The one exception is a
# sidecar's channel tag, which is re-resolved but never changed.
#
# GITHUB_TOKEN, when set, authenticates the GitHub API call (rate limit).

set -euo pipefail

CHART="${1:-}"
TARGET="${2:-}"

if [[ -z "${CHART}" ]]; then
  echo "usage: $0 <chart> [tag|latest|check]" >&2
  exit 1
fi

REPOSITORY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHART_DIRECTORY="${REPOSITORY_ROOT}/${CHART}"
VALUES_FILE="${CHART_DIRECTORY}/values.yaml"
CHART_FILE="${CHART_DIRECTORY}/Chart.yaml"

for required_file in "${VALUES_FILE}" "${CHART_FILE}"; do
  if [[ ! -f "${required_file}" ]]; then
    echo "not a chart directory: ${CHART_DIRECTORY} (missing $(basename "${required_file}"))" >&2
    exit 1
  fi
done

# A version, optionally with the -ankra.N revision suffix the images/ builds in
# this repository publish (v2.3.0-ankra.1: upstream v2.3.0, Ankra rebuild 1).
VERSION_TAG_PATTERN='^v?[0-9]+(\.[0-9]+)+(-ankra\.[0-9]+)?$'

# Where values.yaml holds the image: `image`, or a sidecar's path.
IMAGE_PATH="${IMAGE_PATH:-image}"
if ! [[ "${IMAGE_PATH}" =~ ^[A-Za-z]+(\.[A-Za-z]+)*$ ]]; then
  echo "IMAGE_PATH '${IMAGE_PATH}' is not a dotted values path" >&2
  exit 1
fi
LABEL="${CHART}"
if [[ "${IMAGE_PATH}" != image ]]; then
  LABEL="${CHART} ${IMAGE_PATH}"
fi

for required_tool in curl jq yq; do
  if ! command -v "${required_tool}" >/dev/null 2>&1; then
    echo "missing required tool: ${required_tool}" >&2
    exit 1
  fi
done

REGISTRY="$(yq -r ".${IMAGE_PATH}.registry // \"docker.io\"" "${VALUES_FILE}")"
REPOSITORY="$(yq -r ".${IMAGE_PATH}.repository" "${VALUES_FILE}")"
CURRENT_TAG="$(yq -r ".${IMAGE_PATH}.tag // \"\"" "${VALUES_FILE}")"
CURRENT_DIGEST="$(yq -r ".${IMAGE_PATH}.digest // \"\"" "${VALUES_FILE}")"

if [[ -z "${REPOSITORY}" || "${REPOSITORY}" == "null" ]]; then
  echo "${CHART}: values.yaml has no ${IMAGE_PATH}.repository" >&2
  exit 1
fi

case "${REGISTRY}" in
  docker.io|index.docker.io|registry-1.docker.io)
    REGISTRY_HOST="registry-1.docker.io"
    AUTH_URL="https://auth.docker.io/token?service=registry.docker.io&scope=repository:${REPOSITORY}:pull"
    # Docker Hub official images live under library/.
    if [[ "${REPOSITORY}" != */* ]]; then
      REPOSITORY="library/${REPOSITORY}"
      AUTH_URL="https://auth.docker.io/token?service=registry.docker.io&scope=repository:${REPOSITORY}:pull"
    fi
    ;;
  ghcr.io)
    REGISTRY_HOST="ghcr.io"
    AUTH_URL="https://ghcr.io/token?service=ghcr.io&scope=repository:${REPOSITORY}:pull"
    ;;
  *)
    echo "unsupported registry: ${REGISTRY} (docker.io and ghcr.io only)" >&2
    exit 1
    ;;
esac

TOKEN="$(curl -fsSL --retry 3 --retry-delay 2 "${AUTH_URL}" | jq -r '.token // .access_token')"
if [[ -z "${TOKEN}" || "${TOKEN}" == "null" ]]; then
  echo "could not obtain a pull token for ${REGISTRY}/${REPOSITORY}" >&2
  exit 1
fi

MANIFEST_ACCEPT='application/vnd.oci.image.index.v1+json,application/vnd.docker.distribution.manifest.list.v2+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.v2+json'

resolve_digest() {
  local tag="$1"
  curl -fsSI --retry 3 --retry-delay 2 \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "Accept: ${MANIFEST_ACCEPT}" \
    "https://${REGISTRY_HOST}/v2/${REPOSITORY}/manifests/${tag}" \
    | tr -d '\r' \
    | awk 'tolower($1) == "docker-content-digest:" { print $2 }'
}

list_tags() {
  curl -fsSL --retry 3 --retry-delay 2 \
    -H "Authorization: Bearer ${TOKEN}" \
    "https://${REGISTRY_HOST}/v2/${REPOSITORY}/tags/list?n=1000" \
    | jq -r '.tags[]?'
}

# The upstream GitHub repository (owner/name) the image is released from.
upstream_repository() {
  if [[ -n "${UPSTREAM_REPOSITORY:-}" ]]; then
    printf '%s\n' "${UPSTREAM_REPOSITORY}"
    return 0
  fi
  # Chart.yaml sources name the upstream of the chart's own image only.
  [[ "${IMAGE_PATH}" == image ]] || return 0
  yq -r '.sources[]?' "${CHART_FILE}" \
    | sed -n -E 's#^https://github\.com/([^/]+/[^/]+)/?$#\1#p' \
    | sed -E 's#\.git$##' \
    | grep -v -i -x 'ankraio/ankra-charts' \
    | head -1 || true
}

latest_release_tag() {
  local repository="$1"
  local -a headers=(-H "Accept: application/vnd.github+json")
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    curl -fsSL --retry 3 --retry-delay 2 "${headers[@]}" \
      -H @<(printf 'Authorization: Bearer %s\n' "${GITHUB_TOKEN}") \
      "https://api.github.com/repos/${repository}/releases/latest" | jq -r '.tag_name // empty'
  else
    curl -fsSL --retry 3 --retry-delay 2 "${headers[@]}" \
      "https://api.github.com/repos/${repository}/releases/latest" | jq -r '.tag_name // empty'
  fi
}

# A sidecar pinned to a moving channel (stable) rather than to a version.
is_channel_tag() {
  [[ "${IMAGE_PATH}" != image && -n "$1" && "$1" =~ ^[a-z]+$ ]]
}

# CalVer: a major of 2000 or more (v2026.9.24).
is_calendar_tag() {
  local major="${1#v}"
  major="${major%%.*}"
  ((10#${major} >= 2000))
}

# filter_scheme <calendar|semantic>: keep the tags on stdin in that scheme.
filter_scheme() {
  local scheme="$1" tag
  while IFS= read -r tag; do
    [[ -n "${tag}" ]] || continue
    if is_calendar_tag "${tag}"; then
      [[ "${scheme}" == calendar ]] && printf '%s\n' "${tag}"
    else
      [[ "${scheme}" == semantic ]] && printf '%s\n' "${tag}"
    fi
  done
  return 0
}

newest_tag() {
  # Version-like tags only: no latest, main, edge, or -rc builds.
  local tags repository release="" scheme="" calendar semantic
  tags="$(list_tags | grep -E "${VERSION_TAG_PATTERN}" || true)"
  [[ -n "${tags}" ]] || return 0

  repository="$(upstream_repository)"
  if [[ -n "${repository}" ]]; then
    release="$(latest_release_tag "${repository}" || true)"
    if [[ -n "${release}" ]] && ! [[ "${release}" =~ ${VERSION_TAG_PATTERN} ]]; then
      echo "${repository}'s latest release ${release} is not a version tag; ignoring it" >&2
      release=""
    fi
  fi
  if [[ -n "${release}" ]] && grep -qxF -- "${release}" <<< "${tags}"; then
    { printf '%s\n' "${release}"; grep -E "^${release//./\\.}-ankra\.[0-9]+$" <<< "${tags}" || true; } \
      | sort -V | tail -n1
    return 0
  fi

  calendar="$(filter_scheme calendar <<< "${tags}")"
  semantic="$(filter_scheme semantic <<< "${tags}")"
  if [[ -n "${calendar}" && -n "${semantic}" ]]; then
    if [[ -z "${release}" ]]; then
      echo "${REGISTRY}/${REPOSITORY} has both CalVer and SemVer tags and no upstream release says which is current;" >&2
      echo "pass a tag explicitly, or set UPSTREAM_REPOSITORY=<owner/name>" >&2
      return 1
    fi
    scheme=semantic
    is_calendar_tag "${release}" && scheme=calendar
    echo "${release} (latest ${repository} release) is not in the registry yet; newest ${scheme} tag instead" >&2
    tags="$(filter_scheme "${scheme}" <<< "${tags}")"
  fi
  sort -V <<< "${tags}" | tail -1
}

case "${TARGET}" in
  check)
    latest=""
    if ! is_channel_tag "${CURRENT_TAG}"; then
      latest="$(newest_tag || true)"
    fi
    resolved="$(resolve_digest "${CURRENT_TAG}" || true)"
    printf 'chart:      %s\n' "${LABEL}"
    printf 'image:      %s/%s\n' "${REGISTRY}" "${REPOSITORY}"
    printf 'pinned tag: %s\n' "${CURRENT_TAG}"
    printf 'pinned sha: %s\n' "${CURRENT_DIGEST:-<none>}"
    printf 'registry:   %s\n' "${resolved:-<tag not found>}"
    printf 'newest tag: %s\n' "${latest:-<none>}"
    if [[ -n "${resolved}" && "${resolved}" != "${CURRENT_DIGEST}" ]]; then
      printf 'status:     DIGEST DRIFT - the pinned tag now resolves elsewhere\n'
    elif [[ -n "${latest}" && "${latest}" != "${CURRENT_TAG}" ]]; then
      printf 'status:     BEHIND - %s is available\n' "${latest}"
    else
      printf 'status:     up to date\n'
    fi
    exit 0
    ;;
  latest)
    TARGET_TAG="$(newest_tag)"
    if [[ -z "${TARGET_TAG}" ]]; then
      echo "no version-like tags found for ${REGISTRY}/${REPOSITORY}" >&2
      exit 1
    fi
    ;;
  "")
    TARGET_TAG="${CURRENT_TAG}"
    ;;
  *)
    TARGET_TAG="${TARGET}"
    ;;
esac

if [[ -z "${TARGET_TAG}" ]]; then
  echo "${LABEL}: no tag to resolve; pass one explicitly" >&2
  exit 1
fi

# Whatever its source, the tag is written into values.yaml, Chart.yaml and
# (ci/sync.sh) a sed expression: version-shaped only.
# A channel tag is only ever the one already pinned, so it is never a new value.
if ! [[ "${TARGET_TAG}" =~ ${VERSION_TAG_PATTERN} ]] \
  && ! { [[ "${TARGET_TAG}" == "${CURRENT_TAG}" ]] && is_channel_tag "${TARGET_TAG}"; }; then
  echo "${LABEL}: '${TARGET_TAG}' is not a version tag (${VERSION_TAG_PATTERN})" >&2
  exit 1
fi

TARGET_DIGEST="$(resolve_digest "${TARGET_TAG}")"
if [[ -z "${TARGET_DIGEST}" ]]; then
  echo "${REGISTRY}/${REPOSITORY}:${TARGET_TAG} does not exist" >&2
  exit 1
fi

if [[ "${TARGET_TAG}" == "${CURRENT_TAG}" && "${TARGET_DIGEST}" == "${CURRENT_DIGEST}" ]]; then
  echo "${LABEL}: already pinned to ${TARGET_TAG} (${TARGET_DIGEST})"
  exit 0
fi

# Rewrite the specific lines rather than round-tripping the YAML: yq would drop
# every blank line and comment layout in these hand-maintained files.
IMAGE_REFERENCE="${REGISTRY}/$(yq -r ".${IMAGE_PATH}.repository" "${VALUES_FILE}"):${TARGET_TAG}@${TARGET_DIGEST}"
python3 - "${VALUES_FILE}" "${CHART_FILE}" "${IMAGE_PATH}" "${TARGET_TAG}" "${TARGET_DIGEST}" "${IMAGE_REFERENCE}" <<'PYTHON'
import re
import sys

values_file, chart_file, image_path, tag, digest, image_reference = sys.argv[1:7]


def indent_of(line):
    return len(line) - len(line.lstrip(" "))


def is_content(line):
    return bool(line.strip()) and not line.lstrip().startswith("#")


def find_block(lines, path):
    """The line range holding the children of the mapping at a dotted path."""
    start, end = 0, len(lines)
    for key in path.split("."):
        children = next((indent_of(line) for line in lines[start:end] if is_content(line)), 0)
        header = next(
            (
                number
                for number in range(start, end)
                if re.match(rf"^ {{{children}}}{re.escape(key)}:\s*$", lines[number])
            ),
            None,
        )
        if header is None:
            raise SystemExit(f"{values_file}: no {path}: block")
        start = header + 1
        end = next(
            (
                number
                for number in range(start, end)
                if is_content(lines[number]) and indent_of(lines[number]) <= children
            ),
            end,
        )
    return start, end


# Only the tag/digest lines inside the image's own block.
with open(values_file, encoding="utf-8") as handle:
    lines = handle.readlines()
start, end = find_block(lines, image_path)
for key, value in (("tag", tag), ("digest", digest)):
    for number in range(start, end):
        match = re.match(rf"^(\s+{key}:\s*).*$", lines[number])
        if match:
            lines[number] = f"{match.group(1)}{value}\n"
            break
    else:
        raise SystemExit(f"{values_file}: {image_path} has no {key}: line")
with open(values_file, "w", encoding="utf-8") as handle:
    handle.writelines(lines)

if image_path != "image":
    raise SystemExit(0)

with open(chart_file, encoding="utf-8") as handle:
    content = handle.read()
for pattern, replacement in (
    (r"(?m)^appVersion:\s*.*$", f'appVersion: "{tag}"'),
    (r"(?m)^(\s+image: )\S+$", lambda match: match.group(1) + image_reference),
):
    content, count = re.subn(pattern, replacement, content, count=1)
    if not count:
        raise SystemExit(f"{chart_file}: no line matched {pattern!r}")
with open(chart_file, "w", encoding="utf-8") as handle:
    handle.write(content)
PYTHON

echo "${LABEL}: ${CURRENT_TAG:-<none>} (${CURRENT_DIGEST:-<none>}) -> ${TARGET_TAG} (${TARGET_DIGEST})"

if [[ "${TARGET_TAG}" != "${CURRENT_TAG}" ]]; then
  if [[ "${IMAGE_PATH}" == image ]]; then
    echo "appVersion moved to ${TARGET_TAG}; bump the chart version before publishing." >&2
  else
    echo "${IMAGE_PATH} moved to ${TARGET_TAG}; bump the chart version before publishing." >&2
  fi
  exit 2
fi
exit 0
