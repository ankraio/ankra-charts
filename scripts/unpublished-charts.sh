#!/usr/bin/env bash
# Print, one per line, every chart directory whose Chart.yaml version is not in
# the OCI registry: what charts-publish.yml has to publish.
#
# Only a 404 counts as "not published". A published version is immutable, so any
# other answer (an outage, a rate limit, a refused token) fails the script: read
# as "missing", it would push over a version somebody already installed.
#
# Set GITHUB_TOKEN (packages: read) to ask about a chart that has never been
# published; GHCR answers 403 instead of 404 to an anonymous request for one.
#
# Usage: scripts/unpublished-charts.sh [chart directory...]   (default: every chart)
set -euo pipefail

registry_url="${REGISTRY_URL:-https://ghcr.io}"
repository_prefix="${REPOSITORY_PREFIX:-ankraio/ankra-charts}"

chart_field() {
  # chart_field <field> <chart>: a top-level scalar of <chart>/Chart.yaml.
  awk -v field="^$1:" '$0 ~ field { gsub(/"/, "", $2); print $2; exit }' "$2/Chart.yaml"
}

# manifest_status <repository> <version>: the HTTP status of the version's manifest.
manifest_status() {
  local repository="$1" version="$2" token
  local -a credentials=()
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    credentials=(--user "token:${GITHUB_TOKEN}")
  fi
  # Without a usable token the manifest request below answers 401 or 403, which
  # the caller reports.
  token="$(curl --silent --show-error --retry 5 --retry-all-errors "${credentials[@]}" \
    "${registry_url}/token?service=ghcr.io&scope=repository:${repository}:pull" | jq -r '.token // ""')"
  curl --silent --show-error --retry 5 --output /dev/null --write-out '%{http_code}' \
    --header "Authorization: Bearer ${token}" \
    --header 'Accept: application/vnd.oci.image.manifest.v1+json' \
    "${registry_url}/v2/${repository}/manifests/${version}"
}

if [[ $# -eq 0 ]]; then
  mapfile -t charts < <(bash "$(dirname "$0")/discover-charts.sh" .)
else
  charts=("$@")
fi
if [[ ${#charts[@]} -eq 0 ]]; then
  echo "unpublished-charts: no chart directories found" >&2
  exit 1
fi

for chart in "${charts[@]}"; do
  name="$(chart_field name "${chart}")"
  version="$(chart_field version "${chart}")"
  if [[ -z "${name}" || -z "${version}" ]]; then
    echo "unpublished-charts: ${chart}/Chart.yaml has no name or version" >&2
    exit 1
  fi
  status="$(manifest_status "${repository_prefix}/${name}" "${version}")"
  case "${status}" in
    200) echo "${name} ${version}: published" >&2 ;;
    404)
      echo "${name} ${version}: NOT published" >&2
      printf '%s\n' "${chart}"
      ;;
    *)
      echo "unpublished-charts: ${registry_url} answered ${status} for ${name} ${version}; refusing to guess whether it is published" >&2
      exit 1
      ;;
  esac
done
