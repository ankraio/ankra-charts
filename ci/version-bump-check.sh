#!/usr/bin/env bash
# Refuse a pull request that changes a chart without raising its version, or an
# image under images/ without a new tag.
#
# A published chart version is immutable: the OCI push refuses an existing
# version and the Pages publish skips one, so a change merged under the old
# version is never released, and for a while the two channels served different
# bytes under one version. For every chart directory with changed files
# between the merge base and HEAD, Chart.yaml `version:` must be higher than
# the one on origin/main.
#
# Changes that do not alter what a release ships are exempt: Markdown
# (README.md, CHANGELOG.md, README.md.gotmpl) and the helm-unittest suites
# under <chart>/tests/. A chart that does not exist on main yet has nothing to
# compare with and passes.
#
# A published image tag is immutable too: merged under the old tag, a change to
# images/<name>/ is never published. Every file counts except Markdown, which
# no image build copies in (an image's README describes the published tag and
# changes without a rebuild; distribute-image.sh never moves a tag that exists).
#
# Usage: ci/version-bump-check.sh [base ref, default origin/main]
set -euo pipefail

# shellcheck source=ci/env.sh
source "$(dirname "$0")/env.sh"

repository_url="https://github.com/ankraio/ankra-charts.git"
base_ref="${1:-}"

if [[ -z "${base_ref}" ]]; then
  # The pipeline checkout may be shallow and may hold no main at all.
  if [[ "$(git rev-parse --is-shallow-repository)" == true ]]; then
    git fetch --quiet --unshallow origin 2> /dev/null \
      || git fetch --quiet --unshallow "${repository_url}"
  fi
  git fetch --quiet origin main 2> /dev/null \
    || git fetch --quiet "${repository_url}" main
  base_ref="$(git rev-parse FETCH_HEAD)"
fi

merge_base="$(git merge-base HEAD "${base_ref}")"
echo "comparing HEAD $(git rev-parse --short HEAD) with main $(git rev-parse --short "${base_ref}") (merge base $(git rev-parse --short "${merge_base}"))"

chart_version() {
  # chart_version <commit> <chart>: the version: line of <chart>/Chart.yaml,
  # empty when the chart is not in <commit>. Read before parsing: piped into yq,
  # the failing git show of a new chart failed the pipeline (pipefail) and with
  # it the whole check.
  local chart_file
  chart_file="$(git show "$1:$2/Chart.yaml" 2> /dev/null)" || return 0
  yq -r '.version // ""' <<< "${chart_file}"
}

# is_higher <version> <than>: whether a version comes after another. sort -V
# puts 0.5.0-rc.3 after 0.5.0, while in Semantic Versioning a pre-release comes
# before its release; a tilde sorts before the end of the line, so the
# dash that starts the pre-release is compared as one.
is_higher() {
  local tilde='~'
  local version="${1/-/${tilde}}" than="${2/-/${tilde}}"
  [[ "${version}" != "${than}" ]] \
    && [[ "$(printf '%s\n%s\n' "${than}" "${version}" | sort -V | tail -n1)" == "${version}" ]]
}

# image_tag <commit> <image>: what decides the tag images/<image> is published
# under.
image_tag() {
  if [[ "$2" == checkov ]]; then
    git show "$1:.ankra/pipeline.yaml" | sed -n 's/^ *PUBLIC_IMAGE: //p'
    return
  fi
  git show "$1:images/$2/Dockerfile" 2> /dev/null | sed -nE \
    -e 's/^# (image-(version|revision): .*)/\1/p' \
    -e 's/^# (v[0-9.]+) - the commit is what gets fetched.*/\1/p' \
    -e 's/^ARG UPSTREAM_IMAGE=([^@]+)@.*/\1/p' || true
}

exempt() {
  local chart="$1" path="$2"
  case "${path}" in
    "${chart}/tests/"*) return 0 ;;
    *.md | *.md.gotmpl) return 0 ;;
  esac
  return 1
}

failures=0
checked=0
while IFS= read -r chart; do
  changed=()
  while IFS= read -r path; do
    [[ -n "${path}" ]] || continue
    exempt "${chart}" "${path}" || changed+=("${path}")
  done < <(git diff --name-only "${merge_base}" HEAD -- "${chart}/")
  [[ ${#changed[@]} -gt 0 ]] || continue
  checked=$((checked + 1))

  main_version="$(chart_version "${base_ref}" "${chart}")"
  head_version="$(yq -r '.version // ""' "${chart}/Chart.yaml")"
  if [[ -z "${main_version}" ]]; then
    echo "${chart}: new chart (not on main), version ${head_version}"
    continue
  fi
  if is_higher "${head_version}" "${main_version}"; then
    echo "${chart}: ${main_version} -> ${head_version}"
    continue
  fi

  failures=$((failures + 1))
  echo "ERROR: ${chart}: ${#changed[@]} changed file(s) but version ${head_version} is not higher than main's ${main_version}" >&2
  printf '  %s\n' "${changed[@]:0:10}" >&2
  if [[ ${#changed[@]} -gt 10 ]]; then
    echo "  ... and $((${#changed[@]} - 10)) more" >&2
  fi
  echo "  Raise version: in ${chart}/Chart.yaml (patch for a fix, minor for a default or behaviour change)" >&2
  echo "  and add the change to its artifacthub.io/changes annotation and CHANGELOG.md." >&2
done < <(bash scripts/discover-charts.sh .)

for dockerfile in images/*/Dockerfile; do
  image="$(basename "$(dirname "${dockerfile}")")"
  git diff --quiet "${merge_base}" HEAD -- "images/${image}/" ':(exclude)*.md' && continue
  checked=$((checked + 1))
  if [[ "$(image_tag HEAD "${image}")" != "$(image_tag "${base_ref}" "${image}")" ]]; then
    echo "images/${image}: new tag"
    continue
  fi
  failures=$((failures + 1))
  echo "ERROR: images/${image}: changed, but it would be published under the tag that is already out" >&2
  if [[ "${image}" == checkov ]]; then
    echo "  Raise the -ankra.N suffix of PUBLIC_IMAGE in .ankra/pipeline.yaml." >&2
  else
    echo "  Raise the '# image-version' or '# image-revision' line in ${dockerfile}." >&2
  fi
done

if [[ "${failures}" -gt 0 ]]; then
  echo "version-bump-check: ${failures} chart(s) or image(s) changed without a bump; published versions are immutable" >&2
  exit 1
fi
echo "version-bump-check: ${checked} changed chart(s) and image(s), every one bumped"
