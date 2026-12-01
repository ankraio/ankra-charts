#!/usr/bin/env bash
set -euo pipefail

artifacthub_api_base="${ARTIFACTHUB_API_BASE:-https://artifacthub.io/api/v1}"
artifacthub_organization="${ARTIFACTHUB_ORG:?ARTIFACTHUB_ORG is required}"
artifacthub_api_key_id="${ARTIFACTHUB_API_KEY_ID:?ARTIFACTHUB_API_KEY_ID is required}"
artifacthub_api_key_secret="${ARTIFACTHUB_API_KEY_SECRET:?ARTIFACTHUB_API_KEY_SECRET is required}"
pages_directory="${1:?gh-pages directory path is required}"
pages_url="${PAGES_URL:-https://ankraio.github.io/ankra-charts}"
repository_name="${ARTIFACTHUB_REPO_NAME:-ankra-charts}"
repository_display_name="${ARTIFACTHUB_REPO_DISPLAY_NAME:-Ankra Charts}"
repository_kind="${ARTIFACTHUB_REPO_KIND:-0}"
artifacthub_repo_file="${pages_directory}/artifacthub-repo.yml"

# The API key travels in a header file read by curl (-H @file), never on the
# command line, where any process on the runner could read it from ps.
artifacthub_header_file="$(mktemp)"
chmod 0600 "${artifacthub_header_file}"
trap 'rm -f "${artifacthub_header_file}"' EXIT
printf 'X-API-KEY-ID: %s\nX-API-KEY-SECRET: %s\n' \
  "${artifacthub_api_key_id}" "${artifacthub_api_key_secret}" > "${artifacthub_header_file}"
unset artifacthub_api_key_secret

artifacthub_request() {
  local method="$1"
  local path="$2"
  local body="${3:-}"

  if [[ -n "${body}" ]]; then
    curl -sS -X "${method}" "${artifacthub_api_base}${path}" \
      -H @"${artifacthub_header_file}" \
      -H "Content-Type: application/json" \
      --data "${body}"
  else
    curl -sS -X "${method}" "${artifacthub_api_base}${path}" \
      -H @"${artifacthub_header_file}"
  fi
}

# Look up by URL alone: the URL is unique across Artifact Hub, and combining it
# with org= returns nothing for a repository whose ownership has not been
# established yet, which would make this re-register an entry that exists.
find_repository_id() {
  artifacthub_request GET \
    "/repositories/search?url=${pages_url}" \
    | jq -r '.[0].repository_id // empty'
}

register_repository() {
  local payload
  payload="$(jq -nc \
    --arg kind "${repository_kind}" \
    --arg name "${repository_name}" \
    --arg display_name "${repository_display_name}" \
    --arg url "${pages_url}" \
    '{kind: ($kind | tonumber), name: $name, display_name: $display_name, url: $url}')"

  local response http_status
  response="$(curl -sS -w '\n%{http_code}' -X POST \
    "${artifacthub_api_base}/repositories/org/${artifacthub_organization}" \
    -H @"${artifacthub_header_file}" \
    -H "Content-Type: application/json" \
    --data "${payload}")"
  http_status="${response##*$'\n'}"
  response="${response%$'\n'*}"

  if [[ "${http_status}" == "201" ]]; then
    find_repository_id
    return 0
  fi

  if [[ "${http_status}" == "409" ]] || printf '%s' "${response}" | jq -e '.message | test("already exists"; "i")' >/dev/null 2>&1; then
    find_repository_id
    return 0
  fi

  echo "ArtifactHub repository registration failed (${http_status}): ${response}" >&2
  return 1
}

write_artifacthub_repo_file() {
  local repository_id="$1"

  cat > "${artifacthub_repo_file}" <<EOF
# ArtifactHub repository metadata.
# repositoryID is populated automatically by charts-pages CI and is used by
# ArtifactHub to verify ownership of this Helm repository.
repositoryID: "${repository_id}"
owners:
  - name: Ankra AB
    email: admin@ankra.io
EOF
}

claim_repository_ownership() {
  artifacthub_request PUT \
    "/repositories/org/${artifacthub_organization}/${repository_name}/claim-ownership" \
    >/dev/null
}

if [[ "${ARTIFACTHUB_ACTION:-sync}" == "claim" ]]; then
  echo "Claiming ArtifactHub repository ownership for ${artifacthub_organization}/${repository_name}"
  claim_repository_ownership || true
  exit 0
fi

repository_id="$(find_repository_id)"
if [[ -z "${repository_id}" ]]; then
  echo "Registering ArtifactHub repository ${artifacthub_organization}/${repository_name} for ${pages_url}"
  repository_id="$(register_repository)"
fi

if [[ -z "${repository_id}" ]]; then
  echo "Could not resolve ArtifactHub repository ID for ${pages_url}" >&2
  exit 1
fi

echo "ArtifactHub repository ID: ${repository_id}"
write_artifacthub_repo_file "${repository_id}"
