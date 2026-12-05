#!/usr/bin/env bash
# The per-chart pull request gate: helm lint, helm template of every overlay,
# kubeconform against the Kubernetes and CRD-catalog schemas, helm-unittest,
# and, where a chart has them, the hardening guardrails, a Trivy
# misconfiguration scan and the pinned-image-digest check.
#
# Usage: ci/chart-gate.sh <group>
#   upcloud | digitalocean | cloudflare-operator | gateway-api-crds | kamaji |
#   cosi-controller | hermes-agent | isms-builder | claude-code-openai-wrapper |
#   ankra-cloud
#
# The server-side install checks live in ci/dry-run.sh; this script needs no
# cluster.
set -euo pipefail

# shellcheck source=ci/env.sh
source "$(dirname "$0")/env.sh"

group="${1:?usage: ci/chart-gate.sh <group>}"
rendered="${CI_SCRATCH}/rendered"
mkdir -p "${rendered}"

section() {
  printf '\n==> %s\n' "$*"
}

# private_checkout puts the commit under test in a git repository of this
# step's own, under its scratch directory, and prints the path. The drift
# checks below re-run sync scripts that rewrite chart directories in place
# (sync-kamaji.sh removes kamaji/ before it extracts the chart again), and every
# gate runs beside the charts stage on the one workspace they share. Run in the
# shared checkout, a drift check removed kamaji/ while the charts stage was
# rendering it, which failed with "Chart.yaml file is missing" (ankra-4yhjr9.25).
# Each sync script finds the repository from its own location, so the copy's
# script writes only into the copy.
private_checkout() {
  local destination="${CI_SCRATCH}/private-checkout"
  rm -rf "${destination}"
  mkdir -p "${destination}"
  git archive --format=tar HEAD | tar -x -C "${destination}"
  git -C "${destination}" -c init.defaultBranch=main init --quiet
  git -C "${destination}" add --all
  git -C "${destination}" -c user.name=chart-gate -c user.email=chart-gate@localhost \
    commit --quiet --no-gpg-sign --no-verify --message "the commit under test"
  printf '%s\n' "${destination}"
}

# The Kubernetes version kubeconform validates against; the upcloud charts
# require 1.34+, the rest are checked at 1.31.
kubeconform_kubernetes_version=1.31.0

kubeconform_strict() {
  kubeconform \
    -strict -summary -verbose \
    -kubernetes-version "${kubeconform_kubernetes_version}" \
    -schema-location default \
    -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{ .Group }}/{{ .ResourceKind }}_{{ .ResourceAPIVersion }}.json' \
    -ignore-missing-schemas \
    "$@"
}

unittest_if_present() {
  local chart="$1"
  if [[ -d "${chart}/tests" ]]; then
    section "helm unittest ${chart}"
    helm unittest "${chart}"
  else
    echo "${chart} has no tests/ directory; skipping helm-unittest"
  fi
}

# refuses <chart> <namespace> <description> <part of the refusal> [helm template arguments...]
# Records a failure when the chart renders a configuration it must refuse, or
# refuses it for another reason than the one the case is about.
guardrail_failures=0
refuses() {
  local chart="$1" namespace="$2" description="$3" reason="$4" output
  shift 4
  if output="$(helm template ci "${chart}" --namespace "${namespace}" "$@" 2>&1 > /dev/null)"; then
    echo "FAIL: ${description} was accepted but should have been refused" >&2
    guardrail_failures=1
  elif ! grep -qF -- "${reason}" <<< "${output}"; then
    echo "FAIL: ${description} was refused, but not with '${reason}': ${output}" >&2
    guardrail_failures=1
  else
    echo "refused: ${description}"
  fi
}

# The hardened application charts (hermes-agent, isms-builder,
# claude-code-openai-wrapper) share one gate shape.
hardened_chart_gate() {
  local chart="$1" namespace="$2" secret="$3"

  section "helm lint --strict ${chart} (defaults and every overlay)"
  if [[ "${chart}" == hermes-agent ]]; then
    helm lint --strict "${chart}"
  else
    helm lint --strict "${chart}" --set "secrets.existingSecret=${secret}"
  fi
  for overlay in "${chart}"/values-examples/*.yaml; do
    echo "--> ${overlay}"
    helm lint --strict "${chart}" --values "${overlay}"
  done

  section "helm template ${chart} (defaults and every overlay)"
  helm template ci "${chart}" --namespace "${namespace}" \
    --set "secrets.existingSecret=${secret}" > "${rendered}/${chart}-defaults.yaml"
  for overlay in "${chart}"/values-examples/*.yaml; do
    name="$(basename "${overlay}" .yaml)"
    helm template ci "${chart}" --namespace "${namespace}" --values "${overlay}" \
      > "${rendered}/${chart}-${name}.yaml"
    echo "${name}: $(grep -c '^kind:' "${rendered}/${chart}-${name}.yaml") resources"
  done

  section "kubeconform ${chart}"
  kubeconform_strict "${rendered}"/"${chart}"-*.yaml

  section "helm unittest ${chart}"
  helm unittest "${chart}"

  section "Weak configurations of ${chart} must be refused"
  case "${chart}" in
    hermes-agent)
      refuses "${chart}" "${namespace}" "unpinned image" "image.digest is empty" --set image.digest=
      refuses "${chart}" "${namespace}" "inline API key" "inline secret values are refused" --set secrets.OPENROUTER_API_KEY=ci-placeholder
      refuses "${chart}" "${namespace}" "no NetworkPolicy" "networkPolicy.enabled=false leaves" --set networkPolicy.enabled=false
      refuses "${chart}" "${namespace}" "root user" "do not pin runAsUser" --set podSecurityContext.runAsUser=0
      refuses "${chart}" "${namespace}" "writable root filesystem" "securityContext.readOnlyRootFilesystem must be true" --set securityContext.readOnlyRootFilesystem=false
      refuses "${chart}" "${namespace}" "privilege escalation" "securityContext.allowPrivilegeEscalation must be false" --set securityContext.allowPrivilegeEscalation=true
      refuses "${chart}" "${namespace}" "mounted ServiceAccount token" "serviceAccount.automountServiceAccountToken must be false" --set serviceAccount.automountServiceAccountToken=true
      refuses "${chart}" "${namespace}" "metadata endpoint reachable" "must exclude 169.254.0.0/16" --set 'networkPolicy.egress.excludedCidrs={10.0.0.0/8,172.16.0.0/12,192.168.0.0/16}'
      refuses "${chart}" "${namespace}" "cluster network reachable" "must exclude 10.0.0.0/8" --set 'networkPolicy.egress.excludedCidrs={169.254.0.0/16}'
      refuses "${chart}" "${namespace}" "wildcard CORS" "corsOrigins" --set secrets.existingSecret=h --set apiServer.enabled=true --set apiServer.corsOrigins='*'
      refuses "${chart}" "${namespace}" "unknown values key" "totallyNotAValue" --set secrets.existingSecret=h --set totallyNotAValue=1
      refuses "${chart}" "${namespace}" "inline provider api_key" "inline api_key values on model endpoints are refused" --set secrets.existingSecret=h --set config.values.providers.salad.api=https://ai.salad.cloud/v1 --set config.values.providers.salad.api_key=ci-placeholder
      refuses "${chart}" "${namespace}" "provider key_env the pod lacks" "key_env names SALAD_API_KEY" --set config.values.providers.salad.api=https://ai.salad.cloud/v1 --set config.values.providers.salad.key_env=SALAD_API_KEY
      refuses "${chart}" "${namespace}" "in-cluster model, no egress" "config.values.model.base_url points at" --set secrets.existingSecret=h --set config.values.model.provider=lmstudio --set config.values.model.base_url=http://model.claude.svc:8000/v1
      refuses "${chart}" "${namespace}" "fallback entry without model" "missing property 'model'" --set secrets.existingSecret=h --set 'config.values.fallback_providers[0].provider=openrouter'
      refuses "${chart}" "${namespace}" "removed operator mode" "operator.enabled=true is no longer supported" --set operator.enabled=true
      refuses "${chart}" "${namespace}" "Role reading Secrets" "grants secrets" --set rbac.create=true --set 'rbac.rules[0].apiGroups={}' --set 'rbac.rules[0].resources={secrets}' --set 'rbac.rules[0].verbs={get}'
      refuses "${chart}" "${namespace}" "Role with pods/exec" "grants pods/exec" --set rbac.create=true --set 'rbac.rules[0].apiGroups={}' --set 'rbac.rules[0].resources={pods/exec}' --set 'rbac.rules[0].verbs={create}'
      refuses "${chart}" "${namespace}" "Role with the escalate verb" "grants the escalate verb" --set rbac.create=true --set 'rbac.rules[0].apiGroups={rbac.authorization.k8s.io}' --set 'rbac.rules[0].resources={roles}' --set 'rbac.rules[0].verbs={escalate}'
      refuses "${chart}" "${namespace}" "Role with a resource wildcard" "wildcard" --set rbac.create=true --set 'rbac.rules[0].apiGroups={}' --set 'rbac.rules[0].resources={pods/*}' --set 'rbac.rules[0].verbs={get}'
      refuses "${chart}" "${namespace}" "cluster-wide RBAC" "rbac.clusterWide=true grants" --set rbac.create=true --set rbac.clusterWide=true --set 'rbac.rules[0].apiGroups={}' --set 'rbac.rules[0].resources={pods}' --set 'rbac.rules[0].verbs={get}'
      refuses "${chart}" "${namespace}" "unpinned npm package" "must name an exact version" --set npm.enabled=true --set 'npm.packages={left-pad}'
      refuses "${chart}" "${namespace}" "MCP server at @latest" "must name an exact version" --set mcp.servers.playwright.command=npx --set 'mcp.servers.playwright.args={-y,@playwright/mcp@latest}'
      refuses "${chart}" "${namespace}" "Ingress without TLS" "ingress.enabled=true without ingress.tls" --set secrets.existingSecret=h --set apiServer.enabled=true --set service.enabled=true --set ingress.enabled=true
      refuses "${chart}" "${namespace}" "Camofox image without a digest" "camofox.image.digest is empty" --set camofox.enabled=true --set camofox.image.digest=
      ;;
    isms-builder)
      refuses "${chart}" "${namespace}" "no JWT secret source" "a JWT_SECRET is required"
      refuses "${chart}" "${namespace}" "unpinned image" "image.digest is empty" --set secrets.existingSecret=s --set image.digest=
      refuses "${chart}" "${namespace}" "inline JWT secret" "inline secret values are refused" --set secrets.JWT_SECRET=ci-placeholder-of-32-characters-or-more
      refuses "${chart}" "${namespace}" "no NetworkPolicy" "networkPolicy.enabled=false leaves" --set secrets.existingSecret=s --set networkPolicy.enabled=false
      refuses "${chart}" "${namespace}" "root user" "podSecurityContext.runAsUser must be a non-zero uid" --set secrets.existingSecret=s --set podSecurityContext.runAsUser=0
      refuses "${chart}" "${namespace}" "writable root filesystem" "securityContext.readOnlyRootFilesystem must be true" --set secrets.existingSecret=s --set securityContext.readOnlyRootFilesystem=false
      refuses "${chart}" "${namespace}" "privilege escalation" "securityContext.allowPrivilegeEscalation must be false" --set secrets.existingSecret=s --set securityContext.allowPrivilegeEscalation=true
      refuses "${chart}" "${namespace}" "mounted ServiceAccount token" "serviceAccount.automountServiceAccountToken must be false" --set secrets.existingSecret=s --set serviceAccount.automountServiceAccountToken=true
      refuses "${chart}" "${namespace}" "two replicas" "replicaCount must be 1" --set secrets.existingSecret=s --set replicaCount=2
      refuses "${chart}" "${namespace}" "SQL backend without a host" "requires storage.database.host" --set secrets.existingSecret=s --set storage.backend=postgres
      refuses "${chart}" "${namespace}" "unknown values key" "totallyNotAValue" --set secrets.existingSecret=s --set totallyNotAValue=1
      ;;
    claude-code-openai-wrapper)
      refuses "${chart}" "${namespace}" "no Claude credential source" "requires an ANTHROPIC_API_KEY"
      refuses "${chart}" "${namespace}" "unpinned image" "image.digest is empty" --set secrets.existingSecret=s --set image.digest=
      refuses "${chart}" "${namespace}" "inline API key" "inline secret values are refused" --set secrets.ANTHROPIC_API_KEY=ci-placeholder
      refuses "${chart}" "${namespace}" "no NetworkPolicy" "networkPolicy.enabled=false leaves" --set secrets.existingSecret=s --set networkPolicy.enabled=false
      refuses "${chart}" "${namespace}" "root user" "podSecurityContext.runAsUser must be a non-zero uid" --set secrets.existingSecret=s --set podSecurityContext.runAsUser=0
      refuses "${chart}" "${namespace}" "writable root filesystem" "securityContext.readOnlyRootFilesystem must be true" --set secrets.existingSecret=s --set securityContext.readOnlyRootFilesystem=false
      refuses "${chart}" "${namespace}" "privilege escalation" "securityContext.allowPrivilegeEscalation must be false" --set secrets.existingSecret=s --set securityContext.allowPrivilegeEscalation=true
      refuses "${chart}" "${namespace}" "mounted ServiceAccount token" "serviceAccount.automountServiceAccountToken must be false" --set secrets.existingSecret=s --set serviceAccount.automountServiceAccountToken=true
      refuses "${chart}" "${namespace}" "metadata endpoint reachable" "must exclude 169.254.0.0/16" --set secrets.existingSecret=s --set 'networkPolicy.egress.excludedCidrs={10.0.0.0/8,172.16.0.0/12,192.168.0.0/16}'
      refuses "${chart}" "${namespace}" "cluster network reachable" "must exclude 10.0.0.0/8" --set secrets.existingSecret=s --set 'networkPolicy.egress.excludedCidrs={169.254.0.0/16}'
      refuses "${chart}" "${namespace}" "wildcard CORS" "corsOrigins" --set secrets.existingSecret=s --set 'server.corsOrigins={*}'
      refuses "${chart}" "${namespace}" "unauthenticated Ingress" "requires an API_KEY for its bearer-token protection" --set hardening.allowInlineSecrets=true --set secrets.ANTHROPIC_API_KEY=ci-placeholder --set ingress.enabled=true
      refuses "${chart}" "${namespace}" "unknown values key" "totallyNotAValue" --set secrets.existingSecret=s --set totallyNotAValue=1
      refuses "${chart}" "${namespace}" "unauthenticated LoadBalancer" "requires an API_KEY for its bearer-token protection" --set hardening.allowInlineSecrets=true --set secrets.ANTHROPIC_API_KEY=ci-placeholder --set service.type=LoadBalancer
      refuses "${chart}" "${namespace}" "unauthenticated access from another namespace" "requires an API_KEY for its bearer-token protection" --set hardening.allowInlineSecrets=true --set secrets.ANTHROPIC_API_KEY=ci-placeholder --set 'networkPolicy.ingress.allowedNamespaces={other}'
      refuses "${chart}" "${namespace}" "Ingress without TLS" "ingress.enabled=true without ingress.tls" --set secrets.existingSecret=s --set ingress.enabled=true
      refuses "${chart}" "${namespace}" "shared subscription session" "auth.method=session is for one person's own use" --set secrets.existingSecret=s --set auth.method=session --set 'networkPolicy.ingress.allowedNamespaces={other}'
      refuses "${chart}" "${namespace}" "shared subscription session with hardening off" "auth.method=session is for one person's own use" --set secrets.existingSecret=s --set auth.method=session --set service.type=LoadBalancer --set hardening.enabled=false
      ;;
  esac
  if [[ "${guardrail_failures}" != 0 ]]; then
    exit 1
  fi
  helm template ci "${chart}" --namespace "${namespace}" \
    --set "secrets.existingSecret=${secret}" > /dev/null
  echo "the shipped defaults still render"

  section "trivy misconfiguration scan of ${chart} (production overlay)"
  mkdir -p "${CI_SCRATCH}/scan"
  helm template ci "${chart}" --namespace "${namespace}" \
    --values "${chart}/values-examples/production.yaml" > "${CI_SCRATCH}/scan/manifests.yaml"
  trivy config --quiet --severity HIGH,CRITICAL --exit-code 1 --format table "${CI_SCRATCH}/scan/manifests.yaml"

  section "values.yaml, Chart.yaml and the registry agree on ${chart}'s pinned image"
  image_pin_check "${chart}"
}

image_pin_check() {
  local chart="$1"
  local registry repository tag digest app_version annotated expected
  registry="$(yq -r '.image.registry' "${chart}/values.yaml")"
  repository="$(yq -r '.image.repository' "${chart}/values.yaml")"
  tag="$(yq -r '.image.tag' "${chart}/values.yaml")"
  digest="$(yq -r '.image.digest' "${chart}/values.yaml")"
  app_version="$(yq -r '.appVersion' "${chart}/Chart.yaml")"
  annotated="$(yq -r '.annotations["artifacthub.io/images"]' "${chart}/Chart.yaml" | yq -r '.[0].image')"
  expected="${registry}/${repository}:${tag}@${digest}"

  echo "values.yaml : ${expected}"
  echo "Chart.yaml  : ${annotated}"
  echo "appVersion  : ${app_version}"

  if [[ "${app_version}" != "${tag}" ]]; then
    echo "Chart.yaml appVersion (${app_version}) does not match image.tag (${tag})" >&2
    exit 1
  fi
  if [[ "${annotated}" != "${expected}" ]]; then
    echo "the artifacthub.io/images annotation is stale; run scripts/sync-image-digest.sh ${chart}" >&2
    exit 1
  fi
  if ! git diff --quiet --exit-code -- "${chart}"; then
    echo "${chart} has uncommitted changes before the check; refusing to judge it" >&2
    exit 1
  fi
  local checkout
  checkout="$(private_checkout)"
  "${checkout}/scripts/sync-image-digest.sh" "${chart}" check
  if ! git -C "${checkout}" diff --quiet --exit-code -- "${chart}"; then
    echo "check mode should never write; something is wrong with the sync script" >&2
    exit 1
  fi
  "${checkout}/scripts/sync-image-digest.sh" "${chart}"
  if ! git -C "${checkout}" diff --quiet --exit-code -- "${chart}"; then
    echo "the pinned tag no longer resolves to the pinned digest - the tag moved" >&2
    git -C "${checkout}" --no-pager diff -- "${chart}"
    exit 1
  fi
  echo "the pinned digest still matches the registry"
}

# The objectstorage-sidecar ankra-cloud-cosi runs and the controller
# cosi-controller installs have to come from one COSI release: each speaks the
# objectstorage.k8s.io API of its own release, and the driver needs the
# controller installed first.
cosi_releases_agree() {
  local controller_release sidecar_release
  controller_release="$(yq -r '.appVersion' cosi-controller/Chart.yaml)"
  sidecar_release="$(yq -r '.sidecar.image' ankra-cloud-cosi/values.yaml | sed -E 's#^.*/objectstorage-sidecar:([^@]+)(@.*)?$#\1#')"
  echo "cosi-controller runs the COSI controller ${controller_release}; ankra-cloud-cosi runs objectstorage-sidecar ${sidecar_release}"
  if [[ "${sidecar_release}" != "${controller_release}" ]]; then
    echo "ankra-cloud-cosi's objectstorage-sidecar (${sidecar_release}) and cosi-controller's controller (${controller_release}) are different COSI releases; move them together" >&2
    exit 1
  fi
}

cloud_driver_gate() {
  local chart="$1"
  shift
  local -a values=("$@")

  section "helm lint ${chart}"
  helm lint "${chart}" "${values[@]}"

  section "helm template ${chart}"
  helm template ci "${chart}" --namespace kube-system --kube-version "${kubeconform_kubernetes_version}" \
    "${values[@]}" > "${rendered}/${chart}.yaml"
  wc -l "${rendered}/${chart}.yaml"

  section "kubeconform ${chart}"
  kubeconform_strict "${rendered}/${chart}.yaml"

  unittest_if_present "${chart}"
}

case "${group}" in
  upcloud)
    # Helm 3.14 renders for Kubernetes 1.29 by default, below upcloud-csi's
    # kubeVersion (>=1.34, external-provisioner v6).
    kubeconform_kubernetes_version=1.34.0
    cloud_driver_gate upcloud-ccm \
      --set ccmConfig.clusterID=ci-test --set credentials.username=ci --set credentials.password=ci
    cloud_driver_gate upcloud-csi \
      --set credentials.create=true --set credentials.existingSecret= \
      --set credentials.username=ci --set credentials.password=ci \
      --set storageClasses.defaultClass=maxiops
    ;;

  digitalocean)
    # digitalocean-csi needs Kubernetes 1.34 or newer (external-provisioner v6).
    kubeconform_kubernetes_version=1.34.0
    cloud_driver_gate digitalocean-ccm --set credentials.token=ci
    cloud_driver_gate digitalocean-csi --set credentials.token=ci
    ;;

  cloudflare-operator)
    chart=cloudflare-operator
    section "helm lint ${chart}"
    helm lint "${chart}"
    section "helm template ${chart} (every overlay and every toggle)"
    for overlay in minimal production air-gapped; do
      helm template ci "${chart}" --namespace cloudflare-operator-system \
        -f "${chart}/values-examples/${overlay}.yaml" > "${rendered}/${overlay}.yaml"
    done
    helm template ci "${chart}" --namespace cloudflare-operator-system \
      --set credentials.create=true \
      --set credentials.existingSecret= \
      --set-string credentials.apiToken=ci-token \
      --set-string credentials.accountId=ci-account \
      --set sampleClusterTunnel.enabled=true \
      --set sampleClusterTunnel.cloudflareDomain=example.com \
      --set sampleClusterTunnel.cloudflareEmail=ci@example.com \
      --set originIssuer.enabled=true \
      --set originIssuer.secret.create=true \
      --set originIssuer.secret.existingSecret= \
      --set-string originIssuer.secret.token=ci-origin-token \
      --set metrics.serviceMonitor.enabled=true \
      --set networkPolicy.enabled=true \
      --set replicaCount=2 \
      > "${rendered}/full.yaml"
    section "kubeconform ${chart}"
    for rendered_file in "${rendered}"/*.yaml; do
      echo "--> ${rendered_file}"
      kubeconform \
        -strict \
        -ignore-missing-schemas \
        -skip "CustomResourceDefinition,ClusterTunnel,ClusterOriginIssuer,ServiceMonitor,Certificate,Issuer" \
        -schema-location default \
        -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
        "${rendered_file}"
    done
    section "helm unittest ${chart}"
    helm unittest "${chart}"
    ;;

  gateway-api-crds)
    chart=gateway-api-crds
    section "helm lint --strict ${chart}"
    helm lint --strict "${chart}"
    unittest_if_present "${chart}"

    section "the vendored files match the upstream tag appVersion names"
    tag="$(grep -E '^appVersion:' "${chart}/Chart.yaml" | awk '{print $2}' | tr -d '"')"
    version="$(grep -E '^version:' "${chart}/Chart.yaml" | awk '{print $2}' | tr -d '"')"
    if [[ "${tag}" != "v${version}" ]]; then
      echo "Chart.yaml version ${version} does not match appVersion ${tag}" >&2
      exit 1
    fi
    checkout="$(private_checkout)"
    bash "${checkout}/scripts/sync-gateway-api-crds.sh" "${tag}"
    git -C "${checkout}" diff --exit-code -- "${chart}/templates"

    section "every CRD carries the bundle version the chart names, and is kept on uninstall"
    helm template "${chart}" "${chart}" --kube-version 1.31.0 > "${rendered}/${chart}.yaml"
    yq -o=json -I=0 '.' "${rendered}/${chart}.yaml" > "${rendered}/${chart}.jsonl"
    crd_files="$(find "${chart}/templates" -name 'gateway.networking.k8s.io_*.yaml' ! -name '*vap*' | wc -l | tr -d ' ')"
    python3 - "${tag}" "${rendered}/${chart}.jsonl" "${crd_files}" << 'CHECK'
import json
import sys

tag, path, expected = sys.argv[1], sys.argv[2], int(sys.argv[3])
objects = [json.loads(line) for line in open(path, encoding="utf-8") if line.strip() not in ("", "null")]
crds = [item for item in objects if item["kind"] == "CustomResourceDefinition"]
# One CRD per vendored CRD file; the count follows the upstream release.
if expected == 0 or len(crds) != expected:
    raise SystemExit(f"expected {expected} CRDs (one per vendored CRD file), rendered {len(crds)}")
if not any(item["kind"] == "ValidatingAdmissionPolicy" for item in objects):
    raise SystemExit("the safe-upgrades ValidatingAdmissionPolicy is missing")
for item in objects:
    annotations = item["metadata"].get("annotations") or {}
    if annotations.get("helm.sh/resource-policy") != "keep":
        raise SystemExit(f"{item['metadata']['name']} is not kept on uninstall")
for item in crds:
    annotations = item["metadata"]["annotations"]
    if annotations.get("gateway.networking.k8s.io/bundle-version") != tag:
        raise SystemExit(f"{item['metadata']['name']} is not at {tag}")
    if annotations.get("gateway.networking.k8s.io/channel") != "standard":
        raise SystemExit(f"{item['metadata']['name']} is not the standard channel")
print(f"{len(objects)} objects, {len(crds)} CRDs at {tag}, all kept on uninstall")
CHECK
    ;;

  kamaji)
    chart=kamaji
    section "helm lint --strict ${chart}"
    helm lint --strict "${chart}"
    unittest_if_present "${chart}"

    section "the vendored chart matches upstream clastix/kamaji at its appVersion tag"
    tag="$(yq -r '.appVersion' "${chart}/Chart.yaml")"
    version="$(yq -r '.version' "${chart}/Chart.yaml")"
    if [[ "${tag}" != "${version}-edge" ]]; then
      echo "Chart.yaml version ${version} does not match appVersion ${tag}" >&2
      exit 1
    fi
    if [[ "$(yq -r '.image.tag' "${chart}/values.yaml")" != "${tag}" ]]; then
      echo "values.yaml image.tag is not pinned to ${tag}" >&2
      exit 1
    fi
    digest="$(yq -r '.image.digest // ""' "${chart}/values.yaml")"
    if [[ ! "${digest}" =~ ^sha256:[0-9a-f]{64}$ ]]; then
      echo "values.yaml image.digest is not a sha256 digest: '${digest}'" >&2
      exit 1
    fi
    if [[ "$(yq -r '.dependencies // [] | length' "${chart}/Chart.yaml")" != 0 || -e "${chart}/Chart.lock" || -e "${chart}/charts" ]]; then
      echo "${chart} declares or carries a subchart; kamaji-etcd must stay out" >&2
      exit 1
    fi
    checkout="$(private_checkout)"
    bash "${checkout}/scripts/sync-kamaji.sh" "${tag}"
    if [[ -n "$(git -C "${checkout}" status --porcelain -- "${chart}")" ]]; then
      echo "${chart} differs from what scripts/sync-kamaji.sh ${tag} vendors" >&2
      git -C "${checkout}" status --porcelain -- "${chart}"
      git -C "${checkout}" --no-pager diff -- "${chart}"
      exit 1
    fi

    section "helm template ${chart} (defaults and every toggle)"
    helm template ci "${chart}" --namespace kamaji-system > "${rendered}/${chart}-defaults.yaml"
    helm template ci "${chart}" --namespace kamaji-system \
      --set kubeconfigGenerator.enabled=true \
      --set gatewayAPI.enabled=true \
      --set certManager.issuerRef.name=ci-issuer \
      --set certManager.issuerRef.kind=ClusterIssuer \
      > "${rendered}/${chart}-full.yaml"

    section "kubeconform ${chart}"
    kubeconform_strict "${rendered}/${chart}"-*.yaml

    section "every container runs the pinned image, no default datastore, telemetry off"
    for rendered_file in "${rendered}/${chart}"-*.yaml; do
      images="$(yq -r 'select(.kind == "Deployment") | .spec.template.spec.containers[].image' "${rendered_file}" | { grep -vx -- '---' || true; } | sort -u)"
      if [[ "${images}" != "clastix/kamaji:${tag}@${digest}" ]]; then
        echo "$(basename "${rendered_file}") runs ${images}, not clastix/kamaji:${tag}@${digest}" >&2
        exit 1
      fi
      arguments="$(yq -r 'select(.kind == "Deployment" and .metadata.name == "ci-kamaji") | .spec.template.spec.containers[].args[]' "${rendered_file}" | { grep -vx -- '---' || true; })"
      if grep -q -- '^--datastore=' <<< "${arguments}"; then
        echo "$(basename "${rendered_file}") passes a default --datastore" >&2
        exit 1
      fi
      if ! grep -qx -- '--disable-telemetry' <<< "${arguments}"; then
        echo "$(basename "${rendered_file}") leaves telemetry on" >&2
        exit 1
      fi
      echo "$(basename "${rendered_file}"): ${images}"
    done
    ;;

  ankra-cloud)
    # ankra-cloud-ccm, -csi and -cosi, copied per release from
    # ankraio/ankra-cloud-ccm and ankraio/ankra-cloud-csi. Rendered for 1.34,
    # the floor of the CSI sidecars (external-provisioner v6).
    kubeconform_kubernetes_version=1.34.0
    cloud_driver_gate ankra-cloud-ccm --set api.existingSecret=ci-placeholder
    cloud_driver_gate ankra-cloud-csi --set api.existingSecret=ci-placeholder
    cloud_driver_gate ankra-cloud-cosi --set api.existingSecret=ci-placeholder

    section "kubeconform ankra-cloud-csi with two replicas and the snapshot API, ankra-cloud-cosi with its classes"
    helm template ci ankra-cloud-csi --namespace kube-system --kube-version "${kubeconform_kubernetes_version}" \
      --api-versions snapshot.storage.k8s.io/v1/VolumeSnapshotClass \
      --set api.existingSecret=ci-placeholder --set controller.replicas=2 \
      > "${rendered}/ankra-cloud-csi-ha.yaml"
    helm template ci ankra-cloud-cosi --namespace kube-system --kube-version "${kubeconform_kubernetes_version}" \
      --api-versions objectstorage.k8s.io/v1alpha1/BucketClass \
      --set api.existingSecret=ci-placeholder --set bucketClass.zone=fsn1 --set bucketAccessClass.enabled=true \
      > "${rendered}/ankra-cloud-cosi-classes.yaml"
    kubeconform_strict "${rendered}/ankra-cloud-csi-ha.yaml" "${rendered}/ankra-cloud-cosi-classes.yaml"

    section "ankra-cloud-cosi's sidecar and cosi-controller's controller are one COSI release"
    cosi_releases_agree
    ;;

  cosi-controller)
    chart=cosi-controller
    section "helm lint --strict ${chart}"
    helm lint --strict "${chart}"
    unittest_if_present "${chart}"

    section "the vendored chart matches upstream kubernetes-sigs/container-object-storage-interface at its appVersion tag"
    tag="$(yq -r '.appVersion' "${chart}/Chart.yaml")"
    version="$(yq -r '.version' "${chart}/Chart.yaml")"
    if [[ "${tag}" != "v${version}" ]]; then
      echo "Chart.yaml version ${version} does not match appVersion ${tag}" >&2
      exit 1
    fi
    if [[ "$(yq -r '.image.tag' "${chart}/values.yaml")" != "${tag}" ]]; then
      echo "values.yaml image.tag is not pinned to ${tag}" >&2
      exit 1
    fi
    image="$(yq -r '.image.repository' "${chart}/values.yaml")"
    digest="$(yq -r '.image.digest // ""' "${chart}/values.yaml")"
    if [[ ! "${digest}" =~ ^sha256:[0-9a-f]{64}$ ]]; then
      echo "values.yaml image.digest is not a sha256 digest: '${digest}'" >&2
      exit 1
    fi
    # Re-vendoring at the tag rewrites the CRDs, the RBAC rules and the pinned
    # digest; any difference is drift from upstream or a moved image tag.
    checkout="$(private_checkout)"
    bash "${checkout}/scripts/sync-cosi-controller.sh" "${tag}"
    if [[ -n "$(git -C "${checkout}" status --porcelain -- "${chart}")" ]]; then
      echo "${chart} differs from what scripts/sync-cosi-controller.sh ${tag} vendors" >&2
      git -C "${checkout}" status --porcelain -- "${chart}"
      git -C "${checkout}" --no-pager diff -- "${chart}"
      exit 1
    fi

    section "helm template ${chart} (defaults and every toggle)"
    helm template ci "${chart}" --namespace container-object-storage-system > "${rendered}/${chart}-defaults.yaml"
    helm template ci "${chart}" --namespace container-object-storage-system \
      --set replicas=2 --set verbosity=5 --set priorityClassName=system-cluster-critical \
      --set 'imagePullSecrets[0].name=ci-pull' --set 'nodeSelector.kubernetes\.io/os=linux' \
      --set image.digest= \
      > "${rendered}/${chart}-full.yaml"

    section "kubeconform ${chart}"
    kubeconform_strict "${rendered}/${chart}"-*.yaml

    section "every CRD is kept on uninstall and serves objectstorage.k8s.io/v1alpha1, and the controller runs the pinned image"
    yq -o=json -I=0 '.' "${rendered}/${chart}-defaults.yaml" > "${rendered}/${chart}.jsonl"
    yq -r '.annotations["artifacthub.io/crds"]' "${chart}/Chart.yaml" | yq -o=json -I=0 '[.[].name]' > "${rendered}/${chart}-annotated-crds.json"
    crd_files="$(find "${chart}/templates" -name 'objectstorage.k8s.io_*.yaml' | wc -l | tr -d ' ')"
    python3 - "${rendered}/${chart}.jsonl" "${rendered}/${chart}-annotated-crds.json" "${crd_files}" "${image}:${tag}@${digest}" << 'CHECK'
import json
import sys

path, annotated_path, expected, image = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
objects = [json.loads(line) for line in open(path, encoding="utf-8") if line.strip() not in ("", "null")]
crds = [item for item in objects if item["kind"] == "CustomResourceDefinition"]
if expected == 0 or len(crds) != expected:
    raise SystemExit(f"expected {expected} CRDs (one per vendored CRD file), rendered {len(crds)}")
names = sorted(item["metadata"]["name"] for item in crds)
annotated = sorted(json.load(open(annotated_path, encoding="utf-8")))
if names != annotated:
    raise SystemExit(f"the artifacthub.io/crds annotation lists {annotated}, the chart renders {names}")
for item in crds:
    annotations = item["metadata"].get("annotations") or {}
    name = item["metadata"]["name"]
    if annotations.get("helm.sh/resource-policy") != "keep":
        raise SystemExit(f"{name} is not kept on uninstall")
    if not annotations.get("api-approved.kubernetes.io"):
        raise SystemExit(f"{name} has no api-approved.kubernetes.io annotation; the apiserver refuses it in a k8s.io group")
    served = [(version["name"], version["served"], version["storage"]) for version in item["spec"]["versions"]]
    if served != [("v1alpha1", True, True)]:
        raise SystemExit(f"{name} serves {served}, not objectstorage.k8s.io/v1alpha1 alone")
images = sorted(
    {
        container["image"]
        for item in objects
        if item["kind"] == "Deployment"
        for container in item["spec"]["template"]["spec"]["containers"]
    }
)
if images != [image]:
    raise SystemExit(f"the chart runs {images}, not {image}")
print(f"{len(objects)} objects, {len(crds)} CRDs serving objectstorage.k8s.io/v1alpha1, all kept on uninstall; runs {image}")
CHECK

    section "ankra-cloud-cosi's sidecar and this controller are one COSI release"
    cosi_releases_agree
    ;;

  hermes-agent)
    hardened_chart_gate hermes-agent hermes hermes-credentials
    ;;

  isms-builder)
    hardened_chart_gate isms-builder isms isms-credentials
    ;;

  claude-code-openai-wrapper)
    hardened_chart_gate claude-code-openai-wrapper claude claude-credentials
    ;;

  *)
    echo "ci/chart-gate.sh: unknown group ${group}" >&2
    exit 64
    ;;
esac

section "${group}: every check passed"
