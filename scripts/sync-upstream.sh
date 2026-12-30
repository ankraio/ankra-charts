#!/usr/bin/env bash
# sync-upstream.sh - Sync charts/{upcloud-ccm,upcloud-csi,cloudflare-operator,
# digitalocean-ccm,digitalocean-csi} with the latest upstream releases.
# Idempotent: re-running with the same version produces no git diff.
#
# Usage:
#   ./scripts/sync-upstream.sh check                  # print latest upstream versions, no writes
#   ./scripts/sync-upstream.sh ccm [version]          # bump CCM appVersion (e.g. v1.2.3); default: latest
#   ./scripts/sync-upstream.sh csi [version]          # re-vendor + bump CSI appVersion; default: latest
#   ./scripts/sync-upstream.sh cloudflare [version]   # re-vendor + bump cloudflare-operator appVersion; default: latest
#   ./scripts/sync-upstream.sh do-ccm [version]       # re-vendor + bump digitalocean-ccm appVersion; default: latest
#   ./scripts/sync-upstream.sh do-csi [version]       # re-vendor + bump digitalocean-csi appVersion; default: latest
#
# Exit codes:
#   0 - success, no structural change (image-tag-only diff). Safe to auto-merge.
#   1 - error (network, missing tool, validation failure, an image digest that
#       does not resolve, a download that does not match its checksum). Nothing
#       is proposed: a chart pins its images by digest and the digest wins over
#       the tag at render time, so a sync that moved the tag but kept the old
#       digest would claim a release it does not run.
#   2 - success, but structural change detected in vendored YAML (any vendored
#       file changed beyond image tags and digests, a file was added or removed,
#       or an image moved to another registry or repository). Workflow should
#       label the resulting PR `needs-review`.
#
# Every downloaded upstream file is verified against the checksum upstream
# publishes for it where one exists (a checksums/SHA256SUMS release asset, or
# the sha256 GitHub records for every release asset upload). Files upstream
# publishes no checksum for are fetched at the release tag's commit, not a
# branch. When SYNC_REPORT names a file, a Markdown table of every file with
# its sha256 and what it was verified against is appended to it, for the pull
# request body.
#
# Tools required:
#   curl, yq (mikefarah), python3, sed, awk, jq, crane, sha256sum or shasum.
set -euo pipefail
IFS=$'\n\t'

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHARTS_DIR="${REPO_ROOT}"
CCM_DIR="${CHARTS_DIR}/upcloud-ccm"
CSI_DIR="${CHARTS_DIR}/upcloud-csi"
CSI_VENDOR_DIR="${CSI_DIR}/vendor"
CF_DIR="${CHARTS_DIR}/cloudflare-operator"
CF_VENDOR_DIR="${CF_DIR}/vendor"
DO_CCM_DIR="${CHARTS_DIR}/digitalocean-ccm"
DO_CCM_VENDOR_DIR="${DO_CCM_DIR}/vendor"
DO_CSI_DIR="${CHARTS_DIR}/digitalocean-csi"
DO_CSI_VENDOR_DIR="${DO_CSI_DIR}/vendor"

CCM_GHCR_IMAGE="ghcr.io/upcloudltd/cloud-controller-manager"
CCM_GH_REPO="UpCloudLtd/cloud-controller-manager"
CSI_GH_REPO="UpCloudLtd/upcloud-csi"
CF_GH_REPO="adyanth/cloudflare-operator"
CF_IMAGE="docker.io/adyanth/cloudflare-operator"
DO_CCM_GH_REPO="digitalocean/digitalocean-cloud-controller-manager"
DO_CCM_IMAGE="docker.io/digitalocean/digitalocean-cloud-controller-manager"
DO_CSI_GH_REPO="digitalocean/csi-digitalocean"
DO_CSI_IMAGE="docker.io/digitalocean/do-csi-plugin"

# -------------------------------------------------------------------------
# Helpers
# -------------------------------------------------------------------------

log() { printf '[sync-upstream] %s\n' "$*" >&2; }
die() { log "ERROR: $*"; exit 1; }

# Append a line to the pull request report (SYNC_REPORT), when one is wanted.
report() {
    if [[ -n "${SYNC_REPORT:-}" ]]; then
        printf '%s\n' "$*" >> "${SYNC_REPORT}"
    fi
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

require_tool() {
    command -v "$1" >/dev/null 2>&1 || die "required tool not found: $1"
}

# Read current appVersion from a chart's Chart.yaml.
read_chart_appversion() {
    local chart_dir=$1
    grep -E '^appVersion:' "${chart_dir}/Chart.yaml" | awk '{print $2}' | tr -d '"'
}

# Read current chart version from a chart's Chart.yaml.
read_chart_version() {
    local chart_dir=$1
    grep -E '^version:' "${chart_dir}/Chart.yaml" | awk '{print $2}' | tr -d '"'
}

# Bump the patch part of a SemVer x.y.z.
bump_patch() {
    local v=$1
    local IFS=.
    # shellcheck disable=SC2206
    local parts=($v)
    local p=${parts[2]:-0}
    p=$((p + 1))
    printf '%s.%s.%s\n' "${parts[0]:-0}" "${parts[1]:-0}" "$p"
}

# Replace `appVersion: <whatever>` and `version: <whatever>` in a Chart.yaml.
patch_chart_yaml() {
    local chart_dir=$1 app_version=$2 chart_version=$3
    local f="${chart_dir}/Chart.yaml"
    # Cross-platform sed (BSD/GNU).
    sed -i.bak -E "s|^appVersion:.*$|appVersion: \"${app_version}\"|" "$f"
    sed -i.bak -E "s|^version:.*$|version: ${chart_version}|" "$f"
    rm -f "${f}.bak"
}

# Format-preserving in-place edit of a single nested `tag:` / `digest:` field
# inside a values.yaml `images.<key>:` block. Uses Python (which is available
# everywhere `yq` is) and walks the file line by line, looking for the matching
# image block and patching the requested sub-field while leaving every other
# byte alone - comments, blank lines, indentation all preserved.
patch_values_image_field() {
    local file=$1 image_key=$2 field=$3 value=$4
    require_tool python3
    python3 - "$file" "$image_key" "$field" "$value" <<'PY'
import re
import sys

path, image_key, field, value = sys.argv[1:5]
with open(path, "r", encoding="utf-8") as f:
    lines = f.read().splitlines()

# Find the `images:` line, then the `  <image_key>:` line, then the
# `    <field>:` line and patch it in place. Indentation is significant.
out = []
state = "before_images"   # before_images | in_images | in_target_image
img_re = re.compile(r"^(\s*)" + re.escape(image_key) + r":\s*$")
field_re = re.compile(r"^(\s*)" + re.escape(field) + r":\s*.*$")
images_re = re.compile(r"^images:\s*$")
top_level_re = re.compile(r"^\S")   # any non-indented line resets state
patched = False

for line in lines:
    if state == "before_images" and images_re.match(line):
        state = "in_images"
        out.append(line)
        continue
    if state == "in_images":
        # Leaving the images block.
        if top_level_re.match(line) and not line.startswith("images:"):
            state = "before_images"
            out.append(line)
            continue
        m = img_re.match(line)
        if m:
            state = "in_target_image"
            out.append(line)
            continue
        out.append(line)
        continue
    if state == "in_target_image":
        # Leaving the image block (next image key at the same indent or
        # outdent to top-level).
        if re.match(r"^\s{2}\S", line) and not re.match(r"^\s{4,}", line):
            state = "in_images"
            # Fall through to re-evaluate this line.
            if img_re.match(line):
                out.append(line)
                state = "in_target_image"
                continue
            if top_level_re.match(line) and not line.startswith("images:"):
                state = "before_images"
            out.append(line)
            continue
        if top_level_re.match(line):
            state = "before_images"
            out.append(line)
            continue
        m = field_re.match(line)
        if m and not patched:
            indent = m.group(1)
            # Preserve any trailing inline comment on the original line.
            comment_match = re.match(r"^\s*\S+:\s*\S*(\s+#.*)?$", line)
            comment = (comment_match.group(1) or "") if comment_match else ""
            out.append(f'{indent}{field}: "{value}"{comment}')
            patched = True
            continue
        out.append(line)
        continue
    out.append(line)

# A field that is not where it is expected is an error, not a warning: for a
# digest it would leave the previous release's digest pinned under the new tag.
if not patched:
    sys.exit(
        f"[sync-upstream] ERROR: did not find images.{image_key}.{field} in {path}"
    )

with open(path, "w", encoding="utf-8") as f:
    f.write("\n".join(out) + "\n")
PY
}

patch_csi_image_tag() {
    patch_values_image_field "${CSI_DIR}/values.yaml" "$1" tag "$2"
}

patch_ccm_image_tag() {
    patch_values_image_field "${CCM_DIR}/values.yaml" ccm tag "$1"
}

patch_cf_image_tag() {
    patch_values_image_field "${CF_DIR}/values.yaml" manager tag "$1"
}

patch_do_csi_image_tag() {
    patch_values_image_field "${DO_CSI_DIR}/values.yaml" "$1" tag "$2"
}

# curl with retries for transient failures.
fetch() {
    curl -fsSL --retry 3 --retry-delay 2 "$@"
}

# Honour GITHUB_TOKEN to dodge rate limits in CI and authenticated local runs.
# The token reaches curl as a header file on a descriptor (printf is a shell
# builtin), never as a command-line argument another process could read.
gh_curl() {
    if [[ -n "${GITHUB_TOKEN:-}" ]]; then
        curl -sS --retry 3 --retry-delay 2 -H "Accept: application/vnd.github+json" \
            -H @<(printf 'Authorization: Bearer %s\n' "${GITHUB_TOKEN}") "$@"
    else
        curl -sS --retry 3 --retry-delay 2 -H "Accept: application/vnd.github+json" "$@"
    fi
}

# Fetch latest release tag from GitHub releases API. Empty if 404 or no releases.
gh_latest_release() {
    local repo=$1
    local url="https://api.github.com/repos/${repo}/releases/latest"
    local status body
    body=$(gh_curl -w "\n%{http_code}" "${url}" || true)
    status=$(printf '%s' "$body" | tail -n1)
    body=$(printf '%s' "$body" | sed '$ d')
    if [[ "$status" == "200" ]]; then
        printf '%s' "$body" | jq -r .tag_name
    elif [[ "$status" == "403" ]]; then
        log "GitHub API rate-limited (HTTP 403). Set GITHUB_TOKEN to authenticate."
    fi
}

# Fetch release body text.
gh_release_body() {
    local repo=$1 tag=$2
    gh_curl --fail "https://api.github.com/repos/${repo}/releases/tags/${tag}" | jq -r '.body // ""'
}

# Fall back to the highest SemVer tag visible on GHCR for the given image.
# Requires `crane`; returns empty if crane is unavailable.
ghcr_latest_tag() {
    local image=$1
    if ! command -v crane >/dev/null 2>&1; then
        log "crane not found; skipping GHCR tag fallback"
        return 0
    fi
    crane ls "${image}" 2>/dev/null \
        | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
        | sort -V \
        | tail -n1
}

# The digest of a Docker Hub image as Google's public pull-through cache of
# Docker Hub serves it. Docker Hub refuses anonymous reads (429) once the CI
# node's address, which every job on that node shares, has used up its limit.
# The chart still pulls from docker.io, so a digest Docker Hub never had fails
# the pull. When a tag was pushed again the mirror can be behind, and the digest
# is then the tag's earlier image.
docker_hub_mirror_digest() {
    local image=$1
    [[ "${image}" == docker.io/*/* ]] || return 1
    log "docker.io did not answer for ${image}; reading the digest from mirror.gcr.io"
    crane digest "mirror.gcr.io/${image#docker.io/}"
}

# Resolve an image's (multi-arch index) digest via `crane`. Fails the sync
# when it cannot: the chart's digest overrides its tag at render time, so a
# sync that bumped the tag and kept the old digest would claim vN and run vN-1.
image_digest() {
    local image=$1 digest
    require_tool crane
    digest=$(crane digest "${image}" || docker_hub_mirror_digest "${image}") \
        || die "could not resolve the digest of ${image}; not syncing a chart whose pinned digest would stay on the previous release"
    [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] \
        || die "crane returned '${digest}' for ${image}, not a sha256 digest"
    printf '%s\n' "$digest"
}

# Patch images.<key>.digest in a values file and read it back.
pin_values_digest() {
    local file=$1 key=$2 digest=$3
    patch_values_image_field "${file}" "${key}" digest "${digest}"
    [[ "$(yq -r ".images.${key}.digest" "${file}")" == "${digest}" ]] \
        || die "images.${key}.digest in ${file} did not take ${digest}"
    log "pinned images.${key}.digest = ${digest}"
}

# After a tag change: an image that carries a digest gets the digest of its
# new tag, or the sync fails. An image pinned by tag alone is left alone.
refresh_pinned_digest() {
    local file=$1 key=$2
    local registry repository tag digest
    digest=$(yq -r ".images.${key}.digest // \"\"" "${file}")
    [[ -n "$digest" ]] || return 0
    registry=$(yq -r ".images.${key}.registry // \"\"" "${file}")
    repository=$(yq -r ".images.${key}.repository" "${file}")
    tag=$(yq -r ".images.${key}.tag // \"\"" "${file}")
    [[ -n "$tag" ]] || die "images.${key} in ${file} has a digest but no tag to resolve it from"
    pin_values_digest "${file}" "${key}" "$(image_digest "${registry:+${registry}/}${repository}:${tag}")"
}

# The commit a release tag points at, so every file of one sync comes from the
# same tree even if the tag were moved halfway through.
gh_tag_commit() {
    local repo=$1 tag=$2 sha
    sha=$(gh_curl --fail "https://api.github.com/repos/${repo}/commits/${tag}" | jq -r '.sha // empty') \
        || die "could not resolve ${repo}@${tag} to a commit"
    [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die "could not resolve ${repo}@${tag} to a commit"
    printf '%s\n' "$sha"
}

report_table_header() {
    report ""
    report "**$1** - downloaded files:"
    report ""
    report "| File | sha256 | Verified against |"
    report "|---|---|---|"
}

# fetch_release_asset <repo> <tag> <asset> <dest>: download a release asset and
# verify it against every checksum upstream publishes for it - a
# checksums/SHA256SUMS asset or <asset>.sha256 listing the file, and the sha256
# GitHub recorded when the asset was uploaded. A mismatch fails the sync.
# Upstreams that publish none get the sha256 recorded in the report instead.
fetch_release_asset() {
    local repo=$1 tag=$2 asset=$3 dest=$4
    local release recorded published="" actual sums_asset verified=()
    release=$(gh_curl --fail "https://api.github.com/repos/${repo}/releases/tags/${tag}") \
        || die "could not read the ${repo} ${tag} release"
    recorded=$(jq -r --arg name "${asset}" '.assets[] | select(.name == $name) | .digest // empty' <<<"${release}")
    recorded=${recorded#sha256:}

    while IFS= read -r sums_asset; do
        [[ -n "$sums_asset" ]] || continue
        local single=0
        [[ "$sums_asset" == "${asset}.sha256" ]] && single=1
        published=$(fetch "https://github.com/${repo}/releases/download/${tag}/${sums_asset}" \
            | awk -v name="${asset}" -v single="${single}" '
                # "<sha256>  <file>", "<sha256> *<file>" or a path ending in
                # the file; a lone hash is the per-asset <asset>.sha256 form.
                NF == 1 && single == 1 { print $1; exit }
                { file = $2; sub(/^\*/, "", file); n = split(file, part, "/"); if (part[n] == name) { print $1; exit } }') \
            || die "could not download ${sums_asset} from ${repo} ${tag}"
        if [[ -n "$published" ]]; then
            [[ "$published" =~ ^[0-9a-f]{64}$ ]] \
                || die "${sums_asset} from ${repo} ${tag} lists '${published}' for ${asset}, not a sha256"
            verified+=("${sums_asset}")
            break
        fi
    done < <(jq -r --arg name "${asset}" \
        '.assets[].name | select(test("(?i)(sha256sums|checksums)(\\.txt)?$") or . == ($name + ".sha256"))' <<<"${release}")

    log "downloading ${asset} (${repo} ${tag})"
    fetch "https://github.com/${repo}/releases/download/${tag}/${asset}" -o "${dest}" \
        || die "failed to download ${asset} from ${repo} ${tag}"
    actual=$(sha256_of "${dest}")

    if [[ -n "$published" && "${published}" != "${actual}" ]]; then
        die "${asset} from ${repo} ${tag} has sha256 ${actual}; ${verified[0]} says ${published}"
    fi
    if [[ -n "$recorded" ]]; then
        [[ "${recorded}" == "${actual}" ]] \
            || die "${asset} from ${repo} ${tag} has sha256 ${actual}; GitHub recorded ${recorded} for the upload"
        verified+=("GitHub release asset digest")
    fi
    if [[ ${#verified[@]} -eq 0 ]]; then
        log "WARN: ${repo} publishes no checksum for ${asset}; recording sha256 ${actual}"
        report "| \`${asset}\` | \`${actual}\` | none published upstream - review |"
    else
        local verified_by
        verified_by=$(IFS=,; echo "${verified[*]}")
        report "| \`${asset}\` | \`${actual}\` | ${verified_by//,/, } |"
    fi
}

# fetch_repository_file <repo> <commit> <path> <dest>: a file from the
# repository tree at a fixed commit. Upstreams that ship their manifests this
# way publish no checksum for them, so the sha256 goes into the report.
fetch_repository_file() {
    local repo=$1 commit=$2 path=$3 dest=$4 actual
    log "downloading ${path} (${repo}@${commit:0:12})"
    fetch "https://raw.githubusercontent.com/${repo}/${commit}/${path}" -o "${dest}" \
        || die "failed to download ${path} from ${repo}@${commit}"
    actual=$(sha256_of "${dest}")
    report "| \`${path##*/}\` | \`${actual}\` | none published upstream; fetched at commit \`${commit}\` |"
}

# structural_diff <previous vendor dir> <new vendor dir>: succeeds when the
# new snapshot differs from the previous one in anything but image tags and
# digests, across every vendored file. A file added or removed, or an image
# that moved to another registry or repository, is structural too. Prints the
# files that changed.
structural_diff() {
    python3 - "$1" "$2" <<'PY'
import pathlib
import re
import sys

previous, current = (pathlib.Path(p) for p in sys.argv[1:3])

# image: [registry/]repository[:tag][@digest] keeps the registry and repository
# and drops only the tag and the digest.
image_line = re.compile(r"""^(\s*(?:-\s+)?image:\s*["']?)([^"'\s#]+)(.*)$""")
tag_line = re.compile(r"^(\s*(?:-\s+)?tag:\s*)\S.*$")
digest_line = re.compile(r"^(\s*(?:-\s+)?(?:digest:\s*)?)sha256:[0-9a-f]{64}\s*$")

def repository_of(reference):
    reference = reference.split("@", 1)[0]
    last_slash = reference.rfind("/")
    colon = reference.rfind(":")
    if colon > last_slash:
        reference = reference[:colon]
    return reference

def normalise(path):
    lines = []
    for line in path.read_text(encoding="utf-8").splitlines():
        match = image_line.match(line)
        if match:
            line = match.group(1) + repository_of(match.group(2)) + match.group(3)
        elif tag_line.match(line):
            line = tag_line.sub(r"\1<tag>", line)
        elif digest_line.match(line):
            line = digest_line.sub(r"\1<digest>", line)
        lines.append(line)
    return lines

names = {p.name for p in previous.iterdir() if p.is_file()} | {
    p.name for p in current.iterdir() if p.is_file()
}
changed = []
for name in sorted(names):
    before, after = previous / name, current / name
    if not before.exists():
        changed.append(f"{name} (added)")
    elif not after.exists():
        changed.append(f"{name} (removed)")
    elif normalise(before) != normalise(after):
        changed.append(name)
for name in changed:
    print(name)
sys.exit(0 if changed else 1)
PY
}

# vendor_changed <chart label> <previous dir> <new dir>: structural_diff with
# logging and the report line. A missing previous snapshot cannot prove a
# tag-only change, so it counts as structural.
vendor_changed() {
    local label=$1 previous=$2 current=$3 files
    if [[ ! -d "$previous" ]]; then
        log "no previous vendor snapshot at ${previous}; treating the sync as structural"
        report ""
        report "**${label}**: no previous vendored snapshot to compare with - review every file."
        return 0
    fi
    log "diffing every vendored file ${previous##*/} -> ${current##*/}"
    if files=$(structural_diff "$previous" "$current"); then
        log "structural change in: $(echo "$files" | tr '\n' ' ')"
        report ""
        report "**${label}**: structural change beyond image tags and digests in:"
        while IFS= read -r file; do
            report "- \`${file}\`"
        done <<<"$files"
        return 0
    fi
    return 1
}

# -------------------------------------------------------------------------
# Subcommands
# -------------------------------------------------------------------------

cmd_check() {
    require_tool curl
    require_tool jq

    local ccm_current ccm_latest csi_current csi_latest cf_current cf_latest
    local do_ccm_current do_ccm_latest do_csi_current do_csi_latest
    ccm_current=$(read_chart_appversion "${CCM_DIR}")
    csi_current=$(read_chart_appversion "${CSI_DIR}")
    cf_current=$(read_chart_appversion "${CF_DIR}")
    do_ccm_current=$(read_chart_appversion "${DO_CCM_DIR}")
    do_csi_current=$(read_chart_appversion "${DO_CSI_DIR}")
    ccm_latest=$(gh_latest_release "${CCM_GH_REPO}")
    if [[ -z "$ccm_latest" ]]; then
        ccm_latest=$(ghcr_latest_tag "${CCM_GHCR_IMAGE}")
        ccm_latest="${ccm_latest:+${ccm_latest} (via GHCR)}"
    fi
    csi_latest=$(gh_latest_release "${CSI_GH_REPO}")
    cf_latest=$(gh_latest_release "${CF_GH_REPO}")
    do_ccm_latest=$(gh_latest_release "${DO_CCM_GH_REPO}")
    do_csi_latest=$(gh_latest_release "${DO_CSI_GH_REPO}")

    printf 'chart\tcurrent\tlatest\n'
    printf 'upcloud-ccm\t%s\t%s\n' "${ccm_current:-?}" "${ccm_latest:-?}"
    printf 'upcloud-csi\t%s\t%s\n' "${csi_current:-?}" "${csi_latest:-?}"
    printf 'cloudflare-operator\t%s\t%s\n' "${cf_current:-?}" "${cf_latest:-?}"
    printf 'digitalocean-ccm\t%s\t%s\n' "${do_ccm_current:-?}" "${do_ccm_latest:-?}"
    printf 'digitalocean-csi\t%s\t%s\n' "${do_csi_current:-?}" "${do_csi_latest:-?}"
}

cmd_ccm() {
    require_tool curl
    require_tool jq
    require_tool yq

    local version="${1:-}"
    if [[ -z "$version" ]]; then
        version=$(gh_latest_release "${CCM_GH_REPO}")
        if [[ -z "$version" ]]; then
            log "no GitHub release for ${CCM_GH_REPO}; falling back to GHCR tag listing"
            version=$(ghcr_latest_tag "${CCM_GHCR_IMAGE}")
        fi
    fi
    [[ -n "$version" ]] || die "could not determine latest CCM version (no GH release, no GHCR fallback)"

    log "syncing CCM to ${version}"

    local current
    current=$(read_chart_appversion "${CCM_DIR}")
    if [[ "$current" == "$version" ]]; then
        log "CCM appVersion already ${version}; no-op"
        exit 0
    fi

    # The chart defaults to Ankra's patched rebuild (images/upcloud-ccm,
    # appVersion vX.Y.Z-ankra.N, repository ghcr.io/ankraio/images/...). Its
    # upstream base equal to the latest release means it is current. A newer
    # upstream release needs a new Ankra rebuild first: never write the stock
    # upstream digest into the chart, which would drop the patches and pair a
    # stock digest with Ankra's repository (sync PR #82 on 2026-12-01).
    if [[ "$current" =~ ^(v?[0-9]+(\.[0-9]+)+)-ankra\.[0-9]+$ ]]; then
        local base="${BASH_REMATCH[1]}"
        if [[ "$base" == "$version" ]]; then
            log "CCM appVersion ${current} is Ankra's rebuild of ${version}; no-op"
            exit 0
        fi
        report ""
        report "**upcloud-ccm**: upstream ${version} is out; the chart runs Ankra's rebuild \`${current}\`. Rebuild \`images/upcloud-ccm\` on ${version} (re-check its patches), publish it, then move the chart's digest. Not changed by this sync."
        log "CCM upstream ${version} newer than Ankra rebuild ${current}; needs an images/upcloud-ccm rebuild, chart left alone"
        exit 0
    fi

    # Resolve the digest before writing anything: no digest, no sync.
    local digest
    digest=$(image_digest "${CCM_GHCR_IMAGE}:${version}")

    local new_chart_version
    new_chart_version=$(bump_patch "$(read_chart_version "${CCM_DIR}")")
    patch_chart_yaml "${CCM_DIR}" "${version}" "${new_chart_version}"
    pin_values_digest "${CCM_DIR}/values.yaml" ccm "${digest}"
    report ""
    report "**upcloud-ccm**: \`${CCM_GHCR_IMAGE}:${version}\` pinned at \`${digest}\`."

    log "CCM bumped: ${current} -> ${version} (chart ${new_chart_version})"
}

cmd_csi() {
    require_tool curl
    require_tool jq
    require_tool yq

    local version="${1:-}"
    if [[ -z "$version" ]]; then
        version=$(gh_latest_release "${CSI_GH_REPO}")
    fi
    [[ -n "$version" ]] || die "could not determine latest CSI version"

    log "syncing CSI to ${version}"

    local current
    current=$(read_chart_appversion "${CSI_DIR}")

    # Resolve the driver digest before writing anything: no digest, no sync.
    local digest
    digest=$(image_digest "ghcr.io/upcloudltd/upcloud-csi:${version}")

    local vendor_target="${CSI_VENDOR_DIR}/${version}"
    mkdir -p "${vendor_target}"

    # Download upstream assets.
    report_table_header "upcloud-csi ${version}"
    local assets=(crd-upcloud-csi.yaml rbac-upcloud-csi.yaml setup-upcloud-csi.yaml snapshot-webhook-upcloud-csi.yaml)
    for asset in "${assets[@]}"; do
        fetch_release_asset "${CSI_GH_REPO}" "${version}" "${asset}" "${vendor_target}/${asset}"
    done

    # Point the `current` symlink at the freshly vendored version.
    ln -sfn "${version}" "${CSI_VENDOR_DIR}/current"

    # Detect structural changes vs the previous vendor snapshot.
    local structural_change=0
    if [[ "$current" != "$version" ]] \
        && vendor_changed upcloud-csi "${CSI_VENDOR_DIR}/${current}" "${vendor_target}"; then
        structural_change=1
    fi

    # Extract image tags from the new setup-upcloud-csi.yaml and patch values.yaml.
    extract_and_patch_csi_tags "${vendor_target}/setup-upcloud-csi.yaml"

    # Bump Chart.yaml only when appVersion actually changed.
    if [[ "$current" != "$version" ]]; then
        local new_chart_version
        new_chart_version=$(bump_patch "$(read_chart_version "${CSI_DIR}")")
        patch_chart_yaml "${CSI_DIR}" "${version}" "${new_chart_version}"
        log "CSI bumped: ${current:-?} -> ${version} (chart ${new_chart_version})"
    else
        log "CSI appVersion already ${version}; Chart.yaml left alone"
    fi

    pin_values_digest "${CSI_DIR}/values.yaml" csiDriver "${digest}"
    report ""
    report "**upcloud-csi**: \`ghcr.io/upcloudltd/upcloud-csi:${version}\` pinned at \`${digest}\`."

    if [[ "$structural_change" == "1" ]]; then
        log "STRUCTURAL CHANGE detected - workflow should label PR 'needs-review'"
        exit 2
    fi
    exit 0
}

cmd_cloudflare() {
    require_tool curl
    require_tool jq
    require_tool python3

    local version="${1:-}"
    if [[ -z "$version" ]]; then
        version=$(gh_latest_release "${CF_GH_REPO}")
    fi
    [[ -n "$version" ]] || die "could not determine latest cloudflare-operator version"

    local stripped="${version#v}"
    log "syncing cloudflare-operator to ${version} (chart appVersion ${stripped})"

    local current
    current=$(read_chart_appversion "${CF_DIR}")
    local vendor_target="${CF_VENDOR_DIR}/${version}"
    mkdir -p "${vendor_target}"

    report_table_header "cloudflare-operator ${version}"
    local assets=(cloudflare-operator.yaml cloudflare-operator.crds.yaml)
    for asset in "${assets[@]}"; do
        fetch_release_asset "${CF_GH_REPO}" "${version}" "${asset}" "${vendor_target}/${asset}"
    done

    # Point the `current` symlink at the freshly vendored version.
    ln -sfn "${version}" "${CF_VENDOR_DIR}/current"

    # Detect structural changes vs the previous vendor snapshot (ignoring
    # image tag/digest churn so a digest-only release does not flip the bit).
    local structural_change=0
    if [[ "$current" != "$stripped" ]]; then
        local prev="${CF_VENDOR_DIR}/${current}"
        [[ -d "$prev" ]] || prev="${CF_VENDOR_DIR}/v${current}"
        if vendor_changed cloudflare-operator "${prev}" "${vendor_target}"; then
            structural_change=1
        fi
    fi

    # Re-split the CRDs into templates/crd-<name>.yaml and re-apply our
    # templating patches (conversion webhook service ref + CA injection
    # annotation + resource-policy + chart labels).
    log "re-splitting CRDs into templates/crd-*.yaml"
    python3 - "${vendor_target}/cloudflare-operator.crds.yaml" "${CF_DIR}/templates" <<'PY'
import re, sys, pathlib

src_path, tpl_dir = sys.argv[1:3]
src = pathlib.Path(src_path).read_text()
out_dir = pathlib.Path(tpl_dir)
out_dir.mkdir(exist_ok=True)

# Wipe previous crd-*.yaml so removed CRDs disappear from the chart.
for old in out_dir.glob("crd-*.yaml"):
    old.unlink()

docs = [d for d in re.split(r'^---\s*$', src, flags=re.M) if d.strip()]
for d in docs:
    m = re.search(r'^\s+name:\s*(\S+)$', d, flags=re.M)
    if not m:
        continue
    name = m.group(1)
    short = name.split(".")[0]
    body = d
    body = body.replace(
        "cert-manager.io/inject-ca-from: $(CERTIFICATE_NAMESPACE)/$(CERTIFICATE_NAME)",
        '{{- if .Values.webhook.certManager.enabled }}\n'
        '    cert-manager.io/inject-ca-from: {{ include "cloudflare-operator.namespace" . }}/{{ include "cloudflare-operator.fullname" . }}-serving-cert\n'
        '{{- end }}',
    )
    body = re.sub(
        r'(        service:\n          name: )webhook-service\n          namespace: system',
        r'\1{{ include "cloudflare-operator.fullname" . }}-webhook\n          namespace: {{ include "cloudflare-operator.namespace" . }}',
        body,
    )
    body = re.sub(
        r'^metadata:\n  annotations:\n',
        'metadata:\n  annotations:\n    helm.sh/resource-policy: keep\n',
        body, count=1, flags=re.M,
    )
    lines = body.splitlines()
    if not any(l.startswith("  labels:") for l in lines):
        new_lines = []
        for line in lines:
            if line.startswith("  name:"):
                new_lines.append(
                    '  labels:\n'
                    '    {{- include "cloudflare-operator.labels" . | nindent 4 }}'
                )
            new_lines.append(line)
        body = "\n".join(new_lines)
    wrapped = (
        "{{- if .Values.crds.install -}}\n"
        + body.lstrip("\n")
        + ("\n" if not body.endswith("\n") else "")
        + "{{- end }}\n"
    )
    (out_dir / f"crd-{short}.yaml").write_text(wrapped)
    print("wrote", out_dir / f"crd-{short}.yaml")
PY

    # Extract the manager image tag from the upstream install yaml. Only
    # patch values.yaml when tag != appVersion (otherwise the chart's
    # AppVersion fallback already does the right thing).
    local image_tag
    image_tag=$(grep -oE 'image:\s*adyanth/cloudflare-operator:\S+' "${vendor_target}/cloudflare-operator.yaml" \
        | head -1 | awk -F: '{print $NF}' || true)
    # The digest is resolved for the tag the chart will actually render, and
    # before values.yaml is touched: no digest, no sync.
    local digest
    if [[ -n "$image_tag" && "$image_tag" != "$stripped" ]]; then
        digest=$(image_digest "${CF_IMAGE}:${image_tag}")
        log "patching images.manager.tag = ${image_tag}"
        patch_cf_image_tag "${image_tag}"
    else
        digest=$(image_digest "${CF_IMAGE}:${stripped}")
        # Clear any leftover hard-coded tag so the chart falls back to AppVersion.
        patch_cf_image_tag ""
    fi

    # Bump Chart.yaml only when appVersion actually changed.
    if [[ "$current" != "$stripped" ]]; then
        local new_chart_version
        new_chart_version=$(bump_patch "$(read_chart_version "${CF_DIR}")")
        patch_chart_yaml "${CF_DIR}" "${stripped}" "${new_chart_version}"
        log "cloudflare-operator bumped: ${current:-?} -> ${stripped} (chart ${new_chart_version})"
    else
        log "cloudflare-operator appVersion already ${stripped}; Chart.yaml left alone"
    fi

    pin_values_digest "${CF_DIR}/values.yaml" manager "${digest}"
    report ""
    report "**cloudflare-operator**: \`${CF_IMAGE}:${image_tag:-${stripped}}\` pinned at \`${digest}\`."

    if [[ "$structural_change" == "1" ]]; then
        log "STRUCTURAL CHANGE detected - workflow should label PR 'needs-review'"
        exit 2
    fi
    exit 0
}

cmd_do_ccm() {
    require_tool curl
    require_tool jq

    local version="${1:-}"
    if [[ -z "$version" ]]; then
        version=$(gh_latest_release "${DO_CCM_GH_REPO}")
    fi
    [[ -n "$version" ]] || die "could not determine latest digitalocean-ccm version"

    log "syncing digitalocean-ccm to ${version}"

    local current
    current=$(read_chart_appversion "${DO_CCM_DIR}")

    # Resolve the digest before writing anything: no digest, no sync.
    local digest
    digest=$(image_digest "${DO_CCM_IMAGE}:${version}")

    local vendor_target="${DO_CCM_VENDOR_DIR}/${version}"
    mkdir -p "${vendor_target}"

    # The release manifest lives in the repository tree, not as a release
    # asset; read it at the tag's commit rather than from a moving branch.
    local commit
    commit=$(gh_tag_commit "${DO_CCM_GH_REPO}" "${version}")
    report_table_header "digitalocean-ccm ${version}"
    fetch_repository_file "${DO_CCM_GH_REPO}" "${commit}" \
        "releases/digitalocean-cloud-controller-manager/${version}.yml" \
        "${vendor_target}/digitalocean-cloud-controller-manager.yml"

    # Point the `current` symlink at the freshly vendored version.
    ln -sfn "${version}" "${DO_CCM_VENDOR_DIR}/current"

    # Detect structural changes vs the previous vendor snapshot.
    local structural_change=0
    if [[ "$current" != "$version" ]] \
        && vendor_changed digitalocean-ccm "${DO_CCM_VENDOR_DIR}/${current}" "${vendor_target}"; then
        structural_change=1
    fi

    # Bump Chart.yaml only when appVersion actually changed.
    if [[ "$current" != "$version" ]]; then
        local new_chart_version
        new_chart_version=$(bump_patch "$(read_chart_version "${DO_CCM_DIR}")")
        patch_chart_yaml "${DO_CCM_DIR}" "${version}" "${new_chart_version}"
        log "digitalocean-ccm bumped: ${current:-?} -> ${version} (chart ${new_chart_version})"
    else
        log "digitalocean-ccm appVersion already ${version}; Chart.yaml left alone"
    fi

    pin_values_digest "${DO_CCM_DIR}/values.yaml" ccm "${digest}"
    report ""
    report "**digitalocean-ccm**: \`${DO_CCM_IMAGE}:${version}\` pinned at \`${digest}\`."

    if [[ "$structural_change" == "1" ]]; then
        log "STRUCTURAL CHANGE detected - workflow should label PR 'needs-review'"
        exit 2
    fi
    exit 0
}

cmd_do_csi() {
    require_tool curl
    require_tool jq
    require_tool yq
    require_tool python3

    local version="${1:-}"
    if [[ -z "$version" ]]; then
        version=$(gh_latest_release "${DO_CSI_GH_REPO}")
    fi
    [[ -n "$version" ]] || die "could not determine latest digitalocean-csi version"

    log "syncing digitalocean-csi to ${version}"

    local current
    current=$(read_chart_appversion "${DO_CSI_DIR}")

    # Resolve the driver digest before writing anything: no digest, no sync.
    local digest
    digest=$(image_digest "${DO_CSI_IMAGE}:${version}")

    local vendor_target="${DO_CSI_VENDOR_DIR}/${version}"
    mkdir -p "${vendor_target}"

    # The release manifests live in the repository tree, not as release
    # assets; read them at the tag's commit rather than from a moving branch.
    local commit
    commit=$(gh_tag_commit "${DO_CSI_GH_REPO}" "${version}")
    report_table_header "digitalocean-csi ${version}"
    local assets=(crds.yaml driver.yaml snapshot-controller.yaml)
    for asset in "${assets[@]}"; do
        fetch_repository_file "${DO_CSI_GH_REPO}" "${commit}" \
            "deploy/kubernetes/releases/csi-digitalocean-${version}/${asset}" \
            "${vendor_target}/${asset}"
    done

    # Point the `current` symlink at the freshly vendored version.
    ln -sfn "${version}" "${DO_CSI_VENDOR_DIR}/current"

    # Detect structural changes vs the previous vendor snapshot.
    local structural_change=0
    if [[ "$current" != "$version" ]] \
        && vendor_changed digitalocean-csi "${DO_CSI_VENDOR_DIR}/${current}" "${vendor_target}"; then
        structural_change=1
    fi

    # Re-split the snapshot CRDs into crds/<name>.yaml.
    log "re-splitting CRDs into crds/*.yaml"
    python3 - "${vendor_target}/crds.yaml" "${DO_CSI_DIR}/crds" <<'PY'
import re, sys, pathlib

src_path, crds_dir = sys.argv[1:3]
src = pathlib.Path(src_path).read_text()
out_dir = pathlib.Path(crds_dir)
out_dir.mkdir(exist_ok=True)

for old in out_dir.glob("*.yaml"):
    old.unlink()

docs = [d for d in re.split(r'^---\s*$', src, flags=re.M)
        if d.strip() and 'CustomResourceDefinition' in d]
for d in docs:
    m = re.search(r'^  name:\s*(\S+)$', d, flags=re.M)
    if not m:
        continue
    name = m.group(1)
    out = out_dir / f"{name}.yaml"
    out.write_text(d.strip() + "\n")
    print("wrote", out)
PY

    # Extract sidecar image tags from the new manifests and patch values.yaml.
    extract_and_patch_do_csi_tags "${vendor_target}/driver.yaml" "${vendor_target}/snapshot-controller.yaml"

    # Bump Chart.yaml only when appVersion actually changed.
    if [[ "$current" != "$version" ]]; then
        local new_chart_version
        new_chart_version=$(bump_patch "$(read_chart_version "${DO_CSI_DIR}")")
        patch_chart_yaml "${DO_CSI_DIR}" "${version}" "${new_chart_version}"
        log "digitalocean-csi bumped: ${current:-?} -> ${version} (chart ${new_chart_version})"
    else
        log "digitalocean-csi appVersion already ${version}; Chart.yaml left alone"
    fi

    pin_values_digest "${DO_CSI_DIR}/values.yaml" csiDriver "${digest}"
    report ""
    report "**digitalocean-csi**: \`${DO_CSI_IMAGE}:${version}\` pinned at \`${digest}\`."

    if [[ "$structural_change" == "1" ]]; then
        log "STRUCTURAL CHANGE detected - workflow should label PR 'needs-review'"
        exit 2
    fi
    exit 0
}

# Pull every `image: …` reference from the upstream DO CSI manifests and map
# it to a values.yaml key. The do-csi-plugin image resolves its tag from
# `.Chart.AppVersion`, so only the sidecars are patched.
extract_and_patch_do_csi_tags() {
    require_tool yq

    local images
    images=$(for manifest in "$@"; do
        yq -r '.. | select(has("image")) | .image' "${manifest}" 2>/dev/null
    done \
        | grep -vE '^(---|null)$' \
        | grep -v '^$' \
        | sort -u || true)

    while IFS= read -r image; do
        [[ -n "$image" ]] || continue
        local tag="${image##*:}"
        local repo="${image%:*}"
        local key=""
        case "$repo" in
            *csi-provisioner*)             key=provisioner ;;
            *csi-attacher*)                key=attacher ;;
            *csi-resizer*)                 key=resizer ;;
            *csi-snapshotter*)             key=snapshotter ;;
            *csi-node-driver-registrar*)   key=nodeDriverRegistrar ;;
            *snapshot-controller*)         key=snapshotController ;;
            *do-csi-plugin*)
                log "leaving images.csiDriver.tag empty (chart uses .Chart.AppVersion)"
                patch_do_csi_image_tag "csiDriver" ""
                continue
                ;;
            *alpine*)
                continue
                ;;
            *)
                log "skipping unrecognised image ${image}"
                continue
                ;;
        esac
        log "patching images.${key}.tag = ${tag}"
        patch_do_csi_image_tag "${key}" "${tag}"
        refresh_pinned_digest "${DO_CSI_DIR}/values.yaml" "${key}"
    done <<<"$images"
}

# Succeeds when version $1 sorts strictly after version $2.
version_is_newer() {
    [[ "$1" != "$2" ]] && [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" == "$1" ]]
}

# Pull every `image: …` reference from the upstream setup-upcloud-csi.yaml
# and map it to a values.yaml key. Patches the .tag of each. Skips upstream
# `latest` tags for the csiDriver image - the chart resolves those from
# `.Chart.AppVersion` instead, which keeps `helm install` deterministic.
# The kubernetes-csi sidecar tags only ever move forward: UpCloud's manifests
# still ship the 2022 sidecars, and copying them back would undo the chart's
# own bumps on every sync.
extract_and_patch_csi_tags() {
    local setup_yaml=$1
    require_tool yq

    # `yq` may emit `---` between docs and blank lines for nulls; filter them.
    local images
    images=$(yq -r '.. | select(has("image")) | .image' "${setup_yaml}" 2>/dev/null \
        | grep -vE '^(---|null)$' \
        | grep -v '^$' \
        | sort -u || true)

    while IFS= read -r image; do
        [[ -n "$image" ]] || continue
        local tag="${image##*:}"
        local repo="${image%:*}"
        local key=""
        case "$repo" in
            *csi-provisioner*)             key=provisioner ;;
            *csi-attacher*)                key=attacher ;;
            *csi-resizer*)                 key=resizer ;;
            *csi-snapshotter*)             key=snapshotter ;;
            *csi-node-driver-registrar*)   key=nodeDriverRegistrar ;;
            *snapshot-controller*)         key=snapshotController ;;
            *snapshot-validation-webhook*) key=snapshotValidationWebhook ;;
            *livenessprobe*)               key=livenessProbe ;;
            *ghcr.io/upcloudltd/upcloud-csi*) key=csiDriver ;;
            *)
                log "skipping unrecognised image ${image}"
                continue
                ;;
        esac
        # The upstream YAML pins the csiDriver to `:latest`; the chart pins
        # it to `.Chart.AppVersion` instead, so we keep tag empty.
        if [[ "$key" == "csiDriver" && "$tag" == "latest" ]]; then
            log "leaving images.csiDriver.tag empty (upstream uses :latest; chart uses .Chart.AppVersion)"
            patch_csi_image_tag "csiDriver" ""
            continue
        fi
        if [[ "$key" != "csiDriver" ]]; then
            local current_tag
            current_tag=$(yq -r ".images.${key}.tag // \"\"" "${CSI_DIR}/values.yaml")
            if [[ -n "$current_tag" ]] && ! version_is_newer "$tag" "$current_tag"; then
                log "keeping images.${key}.tag = ${current_tag} (upstream ships ${tag})"
                continue
            fi
        fi
        log "patching images.${key}.tag = ${tag}"
        patch_csi_image_tag "${key}" "${tag}"
        refresh_pinned_digest "${CSI_DIR}/values.yaml" "${key}"
    done <<<"$images"
}

# -------------------------------------------------------------------------
# Dispatcher
# -------------------------------------------------------------------------

main() {
    local cmd="${1:-}"
    shift || true
    case "$cmd" in
        check)      cmd_check      "$@" ;;
        ccm)        cmd_ccm        "$@" ;;
        csi)        cmd_csi        "$@" ;;
        cloudflare) cmd_cloudflare "$@" ;;
        do-ccm)     cmd_do_ccm     "$@" ;;
        do-csi)     cmd_do_csi     "$@" ;;
        ""|-h|--help)
            cat >&2 <<EOF
sync-upstream.sh - sync charts/* with their upstream releases

Usage:
  $0 check                       # print latest upstream versions
  $0 ccm [version]               # bump upcloud-ccm appVersion (default: latest)
  $0 csi [version]               # re-vendor upcloud-csi (default: latest)
  $0 cloudflare [version]        # re-vendor cloudflare-operator (default: latest)
  $0 do-ccm [version]            # re-vendor digitalocean-ccm (default: latest)
  $0 do-csi [version]            # re-vendor digitalocean-csi (default: latest)

Exit codes:
  0 - success, image-tag-only diff
  1 - error
  2 - success, structural change (PR should be labeled 'needs-review')
EOF
            exit 1
            ;;
        *) die "unknown command: ${cmd}" ;;
    esac
}

main "$@"
