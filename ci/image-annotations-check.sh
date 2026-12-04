#!/usr/bin/env bash
# The artifacthub.io/images annotation of every chart lists exactly the images
# the chart renders by default: Artifact Hub scans and shows that list, so a
# stale entry hides the image customers actually run.
#
# An image pinned by digest is compared by repository and digest, because the
# tag next to a digest is only a label; docker.io/ is optional.
#
# Usage: ci/image-annotations-check.sh [chart directory...]   (default: every chart)
set -euo pipefail

# shellcheck source=ci/env.sh
source "$(dirname "$0")/env.sh"

# The values a chart refuses to render without; everything else stays default.
required_values() {
  case "$1" in
    ankra-cloud-*) echo "api.existingSecret=ci" ;;
    claude-code-openai-wrapper | isms-builder) echo "secrets.existingSecret=ci" ;;
    digitalocean-*) echo "credentials.token=ci" ;;
    psono) echo "base_url=https://psono.example.com,domain=example.com" ;;
    upcloud-ccm) echo "ccmConfig.clusterID=ci,credentials.username=ci,credentials.password=ci" ;;
  esac
}

normalise() {
  sed -E 's#^docker\.io/##; s#:[^:/@]+@sha256:#@sha256:#' | sort -u
}

if [[ $# -eq 0 ]]; then
  mapfile -t charts < <(bash scripts/discover-charts.sh .)
else
  charts=("$@")
fi

failures=0
for chart in "${charts[@]}"; do
  rendered="${CI_SCRATCH}/images-${chart}.yaml"
  # 1.34 is the highest kubeVersion floor of any chart here.
  helm template ci "${chart}" --namespace ci --kube-version 1.34.0 \
    --set "$(required_values "${chart}")" > "${rendered}"
  images="$(yq -N -r '.. | select(tag == "!!map") | .image | select(tag == "!!str")' "${rendered}" | normalise)"
  annotated="$(yq -r '.annotations["artifacthub.io/images"] // "[]"' "${chart}/Chart.yaml" | yq -r '.[].image' | normalise)"
  if [[ "${images}" == "${annotated}" ]]; then
    echo "${chart}: $(grep -c . <<< "${images}" || true) image(s)"
    continue
  fi
  # ankra-cloud-cosi's next release corrects its annotation; this exception goes
  # with it (ankra-4yhjr9.15).
  [[ "${chart}" == ankra-cloud-cosi ]] || failures=$((failures + 1))
  echo "${chart}/Chart.yaml artifacthub.io/images does not match the images it renders by default (- annotation, + rendered):" >&2
  diff <(echo "${annotated}") <(echo "${images}") | sed -n 's/^</  -/p; s/^>/  +/p' >&2 || true
done

if [[ "${failures}" -gt 0 ]]; then
  echo "image-annotations-check: ${failures} chart(s) with a stale artifacthub.io/images annotation" >&2
  exit 1
fi
