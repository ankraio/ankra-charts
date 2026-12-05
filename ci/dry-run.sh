#!/usr/bin/env bash
# Server-side install checks against a real kube-apiserver of one Kubernetes
# minor: `helm install --dry-run=server` for every chart that cannot become
# Ready without its cloud or model provider, a real install of
# gateway-api-crds (CRDs only, so it needs no kubelet), the kamaji CRDs, and a
# real install of cosi-controller with ankra-cloud-cosi checked against it.
#
# Usage: ci/dry-run.sh <envtest version>   (one installed by ci/tools.sh)
#
# GitHub Actions ran this on kind. Kind needs Docker and a privileged runner,
# which an Ankra Pipelines step is not, so this starts the envtest builds of
# etcd and kube-apiserver as plain processes instead: the same apiserver, its
# schema validation, admission and RBAC, without nodes. The checks that have
# to start a container (the kind smoke tests) stay in
# .github/workflows/charts-smoke.yml.
set -euo pipefail

# shellcheck source=ci/env.sh
source "$(dirname "$0")/env.sh"

kubernetes_version="${1:?usage: ci/dry-run.sh <envtest version>}"
binaries="${CI_TOOLS}/envtest/${kubernetes_version}"
if [[ ! -x "${binaries}/kube-apiserver" ]]; then
  echo "dry-run: no kube-apiserver ${kubernetes_version} under ${binaries}; run ci/tools.sh first" >&2
  exit 1
fi
export PATH="${binaries}:${PATH}"

state="${CI_SCRATCH}/apiserver"
rm -rf "${state}"
mkdir -p "${state}/etcd" "${state}/certs"

section() {
  printf '\n==> %s\n' "$*"
}

processes=()
stop_cluster() {
  local status=$?
  for process in "${processes[@]}"; do
    kill "${process}" 2> /dev/null || true
  done
  # kube-apiserver 1.36 can outlive SIGTERM for a long while (graceful
  # termination with no load balancer to drain), which held the step until its
  # timeout; give both processes 15 seconds, then kill them.
  for _ in $(seq 1 15); do
    alive=false
    for process in "${processes[@]}"; do
      kill -0 "${process}" 2> /dev/null && alive=true
    done
    [[ "${alive}" == false ]] && break
    sleep 1
  done
  for process in "${processes[@]}"; do
    kill -9 "${process}" 2> /dev/null || true
  done
  wait 2> /dev/null || true
  if [[ "${status}" != 0 ]]; then
    echo "--- etcd log (tail)"
    tail -n 40 "${state}/etcd.log" 2> /dev/null || true
    echo "--- kube-apiserver log (tail)"
    tail -n 80 "${state}/kube-apiserver.log" 2> /dev/null || true
  fi
  rm -rf "${state}"
  exit "${status}"
}
trap stop_cluster EXIT

section "starting etcd and kube-apiserver ${kubernetes_version}"
etcd \
  --name ci \
  --data-dir "${state}/etcd" \
  --listen-client-urls http://127.0.0.1:2379 \
  --advertise-client-urls http://127.0.0.1:2379 \
  --listen-peer-urls http://127.0.0.1:2380 \
  --initial-advertise-peer-urls http://127.0.0.1:2380 \
  --initial-cluster ci=http://127.0.0.1:2380 \
  --unsafe-no-fsync \
  > "${state}/etcd.log" 2>&1 &
processes+=("$!")

openssl genrsa -out "${state}/service-account.key" 2048 2> /dev/null
openssl rsa -in "${state}/service-account.key" -pubout -out "${state}/service-account.pub" 2> /dev/null
token="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
printf '%s,ci-admin,ci-admin,"system:masters"\n' "${token}" > "${state}/tokens.csv"

kube-apiserver \
  --etcd-servers http://127.0.0.1:2379 \
  --cert-dir "${state}/certs" \
  --bind-address 127.0.0.1 \
  --advertise-address 127.0.0.1 \
  --secure-port 6443 \
  --service-cluster-ip-range 10.0.0.0/24 \
  --allow-privileged=true \
  --authorization-mode RBAC \
  --token-auth-file "${state}/tokens.csv" \
  --service-account-issuer https://kubernetes.default.svc \
  --service-account-key-file "${state}/service-account.pub" \
  --service-account-signing-key-file "${state}/service-account.key" \
  > "${state}/kube-apiserver.log" 2>&1 &
processes+=("$!")

export KUBECONFIG="${state}/kubeconfig"
kubectl config set-cluster ci --server https://127.0.0.1:6443 --insecure-skip-tls-verify=true > /dev/null
kubectl config set-credentials ci-admin --token "${token}" > /dev/null
kubectl config set-context ci --cluster ci --user ci-admin > /dev/null
kubectl config use-context ci > /dev/null

for _ in $(seq 1 90); do
  if kubectl get --raw /readyz > /dev/null 2>&1 && kubectl get namespace default > /dev/null 2>&1; then
    break
  fi
  sleep 2
done
kubectl get --raw /readyz > /dev/null
kubectl version

create_namespace() {
  kubectl create namespace "$1" --dry-run=client -o yaml | kubectl apply -f - > /dev/null
}

apply_crds() {
  kubectl apply --server-side --force-conflicts -f "$1" > /dev/null
  kubectl wait --for=condition=Established --timeout=60s crd --all > /dev/null
}

kubernetes_minor="$(cut -d. -f2 <<< "${kubernetes_version}")"
# upcloud-csi and digitalocean-csi require Kubernetes 1.34+ (external-provisioner
# v6; each Chart.yaml's kubeVersion), so the upcloud and digitalocean charts run
# on the 1.34-1.36 legs and every other chart on 1.27-1.31, the minors each chart
# was gated on under GitHub Actions.
if (( kubernetes_minor >= 34 )); then
  section "upcloud-ccm and upcloud-csi"
  create_namespace ccm-ci
  helm install ccm upcloud-ccm --namespace ccm-ci --dry-run=server \
    --set ccmConfig.clusterID=ci-test --set credentials.username=ci --set credentials.password=ci > /dev/null
  apply_crds upcloud-csi/crds/
  create_namespace csi-ci
  helm install csi upcloud-csi --namespace csi-ci --dry-run=server \
    --set credentials.create=true --set credentials.existingSecret= \
    --set credentials.username=ci --set credentials.password=ci \
    --set storageClasses.defaultClass=maxiops > /dev/null

  section "digitalocean-ccm and digitalocean-csi"
  create_namespace do-ccm-ci
  helm install ccm digitalocean-ccm --namespace do-ccm-ci --dry-run=server --set credentials.token=ci > /dev/null
  apply_crds digitalocean-csi/crds/
  create_namespace do-csi-ci
  helm install csi digitalocean-csi --namespace do-csi-ci --dry-run=server --set credentials.token=ci > /dev/null

  # kamaji's controller needs cert-manager, which this apiserver does not have,
  # so only its CRDs are checked here: the apiserver accepts every schema and
  # validation rule and establishes all three (TenantControlPlane is ~750 KiB).
  section "kamaji CRDs"
  apply_crds kamaji/crds/
  kubectl get crd tenantcontrolplanes.kamaji.clastix.io datastores.kamaji.clastix.io \
    kubeconfiggenerators.kamaji.clastix.io
else
  # digitalocean-ccm still supports 1.27+; only the CSI chart moved to 1.34.
  section "digitalocean-ccm"
  create_namespace do-ccm-ci
  helm install ccm digitalocean-ccm --namespace do-ccm-ci --dry-run=server --set credentials.token=ci > /dev/null

  section "hermes-agent"
  create_namespace hermes-ci
  kubectl -n hermes-ci create secret generic hermes-credentials \
    --from-literal=OPENROUTER_API_KEY=ci --from-literal=API_SERVER_KEY=ci > /dev/null
  helm install hermes hermes-agent --namespace hermes-ci --dry-run=server \
    --set secrets.existingSecret=hermes-credentials > /dev/null
  helm install hermes-api hermes-agent --namespace hermes-ci --dry-run=server \
    --set secrets.existingSecret=hermes-credentials \
    --set apiServer.enabled=true --set service.enabled=true \
    --set ingress.enabled=true --set ingress.className=nginx \
    --set 'ingress.tls[0].secretName=hermes-tls' --set 'ingress.tls[0].hosts[0]=hermes.local' > /dev/null

  section "isms-builder"
  create_namespace isms-ci
  kubectl -n isms-ci create secret generic isms-credentials --from-literal=JWT_SECRET=ci-placeholder > /dev/null
  helm install isms isms-builder --namespace isms-ci --dry-run=server \
    --set secrets.existingSecret=isms-credentials > /dev/null
  helm install isms-ingress isms-builder --namespace isms-ci --dry-run=server \
    --set secrets.existingSecret=isms-credentials \
    --set ingress.enabled=true --set ingress.className=traefik \
    --set 'ingress.tls[0].secretName=isms-tls' --set 'ingress.tls[0].hosts[0]=isms.local' > /dev/null
  helm install isms-postgres isms-builder --namespace isms-ci --dry-run=server \
    --values isms-builder/values-examples/postgres.yaml > /dev/null

  section "claude-code-openai-wrapper"
  create_namespace claude-ci
  kubectl -n claude-ci create secret generic claude-credentials \
    --from-literal=ANTHROPIC_API_KEY=ci-placeholder --from-literal=API_KEY=ci-token > /dev/null
  helm install claude-wrapper claude-code-openai-wrapper --namespace claude-ci --dry-run=server \
    --set secrets.existingSecret=claude-credentials > /dev/null
  helm install claude-wrapper-ingress claude-code-openai-wrapper --namespace claude-ci --dry-run=server \
    --set secrets.existingSecret=claude-credentials \
    --set ingress.enabled=true --set ingress.className=nginx \
    --set 'ingress.tls[0].secretName=claude-wrapper-tls' --set 'ingress.tls[0].hosts[0]=claude-wrapper.local' > /dev/null
  helm install claude-wrapper-bedrock claude-code-openai-wrapper --namespace claude-ci --dry-run=server \
    --values claude-code-openai-wrapper/values-examples/bedrock.yaml > /dev/null

  if [[ "${kubernetes_minor}" == 31 ]]; then
    # The check that matters for this chart: Helm stores the whole chart in its
    # release Secret and the apiserver refuses one over 1 MiB, which neither
    # helm lint nor helm template can see. CRDs need no kubelet, so this is a
    # real install, not a dry-run.
    section "gateway-api-crds (real install, release Secret size, uninstall keeps the CRDs)"
    helm install gateway-api-crds gateway-api-crds -n gateway-system --create-namespace --wait --timeout 3m > /dev/null
    kubectl get crd httproutes.gateway.networking.k8s.io gateways.gateway.networking.k8s.io gatewayclasses.gateway.networking.k8s.io
    size="$(kubectl get secret -n gateway-system sh.helm.release.v1.gateway-api-crds.v1 -o json \
      | python3 -c 'import base64,json,sys; print(len(base64.b64decode(json.load(sys.stdin)["data"]["release"])))')"
    echo "release Secret data: ${size} bytes (the apiserver refuses over 1048576)"
    if [[ "${size}" -gt 900000 ]]; then
      echo "the release Secret is ${size} bytes, too close to the 1 MiB limit" >&2
      exit 1
    fi
    helm uninstall gateway-api-crds -n gateway-system --wait --timeout 2m > /dev/null
    kubectl get crd httproutes.gateway.networking.k8s.io > /dev/null
    echo "uninstall kept the CRDs"
  fi
fi

# cosi-controller for real on every minor ankra-cloud-cosi supports (1.27+):
# its CRDs and RBAC need no kubelet, and its Deployment is created and never
# scheduled. Then ankra-cloud-cosi against the API it serves, so the apiserver
# validates the BucketClass and BucketAccessClass the driver chart renders only
# when the cluster serves objectstorage.k8s.io/v1alpha1, and the BucketClaim and
# BucketAccess its README shows. Uninstalling must keep the CRDs.
section "cosi-controller (real install, uninstall keeps the CRDs) and ankra-cloud-cosi against its CRDs"
cosi_crds=(bucketclasses bucketclaims buckets bucketaccessclasses bucketaccesses)
helm install cosi-controller cosi-controller -n container-object-storage-system --create-namespace > /dev/null
for crd in "${cosi_crds[@]}"; do
  kubectl wait --for=condition=Established --timeout=60s "crd/${crd}.objectstorage.k8s.io" > /dev/null
done
kubectl get crd "${cosi_crds[@]/%/.objectstorage.k8s.io}"
# Discovery lists a new group a moment after its CRDs are Established, and Helm
# reads its capabilities from discovery.
for _ in $(seq 1 30); do
  kubectl get --raw /apis/objectstorage.k8s.io/v1alpha1 > /dev/null 2>&1 && break
  sleep 1
done
kubectl get --raw /apis/objectstorage.k8s.io/v1alpha1 > /dev/null
cosi_manifest="$(helm install ankra-cloud-cosi ankra-cloud-cosi -n kube-system --dry-run=server \
  --set api.existingSecret=ci --set bucketClass.zone=ci-zone)"
for kind in BucketClass BucketAccessClass; do
  if ! grep -qx "kind: ${kind}" <<< "${cosi_manifest}"; then
    echo "ankra-cloud-cosi rendered no ${kind} against a cluster serving objectstorage.k8s.io/v1alpha1" >&2
    exit 1
  fi
done
create_namespace cosi-ci
kubectl apply --dry-run=server -n cosi-ci -f - > /dev/null << 'CLAIM'
apiVersion: objectstorage.k8s.io/v1alpha1
kind: BucketClaim
metadata:
  name: uploads
spec:
  bucketClassName: ankra-objects
  protocols: ["S3"]
---
apiVersion: objectstorage.k8s.io/v1alpha1
kind: BucketAccess
metadata:
  name: uploads
spec:
  bucketClaimName: uploads
  bucketAccessClassName: ankra-objects-key
  credentialsSecretName: uploads-s3
  protocol: S3
CLAIM
echo "ankra-cloud-cosi's classes and its README's BucketClaim and BucketAccess pass the apiserver"
helm uninstall cosi-controller -n container-object-storage-system --wait --timeout 2m > /dev/null
kubectl get crd "${cosi_crds[@]/%/.objectstorage.k8s.io}" > /dev/null
echo "uninstall kept the CRDs"

section "every server-side check passed on kube-apiserver ${kubernetes_version}"
