#!/usr/bin/env bash
# Install the pinned CI toolchain into ${CI_TOOLS} (the shared pipeline
# workspace), verifying every download against the sha256/sha512 recorded here.
#
# Ankra Pipelines steps run unprivileged on a read-only root file system, so
# nothing can be installed system-wide: the `tools` stage runs this once and
# every later stage puts ${CI_TOOLS}/bin on PATH (ci/env.sh). Re-running it is a
# no-op for anything already installed. Bumping a tool means changing its
# version and both architecture hashes below.
set -euo pipefail

# shellcheck source=ci/env.sh
source "$(dirname "$0")/env.sh"

case "$(uname -m)" in
  x86_64 | amd64) architecture=amd64 ;;
  aarch64 | arm64) architecture=arm64 ;;
  *)
    echo "tools: unsupported architecture $(uname -m)" >&2
    exit 1
    ;;
esac

HELM_VERSION=v3.22.1
# helm-unittest stays at 0.5.2: no later release passes every existing suite
# (checked 2026-11-30 on Helm v3.22.1, 0.6.0 through 1.3.0). 1.3.0 fails two
# cases: isms-builder tests/hardening_test.yaml "refuses an unknown storage
# backend" (values.schema.json now rejects the value before the template's
# fail message, so the errorPattern must match the schema error), and
# upcloud-ccm tests/configmap_test.yaml "renders nodeScopeSelector" (an escaped
# dot in a `set:` key is split; use a nested map). 0.6.x panics on an
# upcloud-csi failedTemplate case. Moving to 1.x is those two test edits.
HELM_UNITTEST_VERSION=0.5.2
KUBECONFORM_VERSION=v0.8.0
YQ_VERSION=v4.54.3
JQ_VERSION=1.8.2
SHELLCHECK_VERSION=v0.10.0
GITLEAKS_VERSION=8.30.1
TRIVY_VERSION=0.76.2
CRANE_VERSION=v0.20.2
# Real kube-apiserver + etcd builds for the server-side dry-run matrix
# (ci/dry-run.sh), published by kubernetes-sigs/controller-tools.
ENVTEST_VERSIONS=(1.27.1 1.29.5 1.31.0 1.34.1 1.35.0 1.36.2)

declare -A sha256=(
  [helm-amd64]=896cf63684a42a723d61c980369d6e588330927deb13676ca0d85006dd6da0ea
  [helm-arm64]=4c29e286b279d170fa048ddfc3e4e83dcd069ca9c52102766ba672d7149e694d
  [helm-unittest-amd64]=36aa3d18478d717bc6a2fac1283a91c0eca347f7b22bd17b831c1c061c40bbed
  [helm-unittest-arm64]=8b4a2baa6fa3501511de7de046d715fcfaa57a8e6ddc977402a85963c4ca6f81
  [kubeconform-amd64]=9bc2bffbf71f261128533edaf912153948b7ff238f9a531ae6d34466ec287883
  [kubeconform-arm64]=1f53fc8e81258197a35e8603054162a5af1de8c5af13746c71ab680d9534ed87
  [yq-amd64]=129534601871538efe0ba4c5e62a34fb1d5f469bcb975c4fddeb467d82974973
  [yq-arm64]=89f69310b61b68d1245065a1241d1fc843f7a36cd6103ffd77ad987613bd1b67
  [jq-amd64]=b1c22172dd303f3be49e935aa56aa48a8b7a46e0bc838b4997d3bb451495870f
  [jq-arm64]=8b85c817833814ddca00a144c33705546355afccf0cf39b188f3cdb48b852309
  [shellcheck-amd64]=6c881ab0698e4e6ea235245f22832860544f17ba386442fe7e9d629f8cbedf87
  [shellcheck-arm64]=324a7e89de8fa2aed0d0c28f3dab59cf84c6d74264022c00c22af665ed1a09bb
  [gitleaks-amd64]=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
  [gitleaks-arm64]=e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080
  [trivy-amd64]=bc0fc726e017b8927a62b2d3531d7a84ee01769daf5c99ed866dced54089fdbf
  [trivy-arm64]=ab9d51f86e6a5fb936f605faff6b593ac51bc378fff4d3e8b9d58358b9c367c3
  [crane-amd64]=c14340087103ba9dadf61d45acd20675490fd0ccbd56ac7901fc1b502137f44b
  [crane-arm64]=aff0db48825124c9331ea310057214bd4e92c01aa2e414d539e9659841d9422a
)

declare -A envtest_sha512=(
  [1.27.1-amd64]=607ffc315583a654a7ce6d9ee1bc0ce18ba85750a13f7d972effe253a53e3bb9910f5fb083ebafd7802d39192226493013b9c88108ceeaaa8192323099cf7a9e
  [1.27.1-arm64]=4505684de16e556fea03ea2a9c60bd543dd263b3d07e56bfa2391f09a05edb7c65da3c4544e1d6b6b14b05b9ed991df88385e59911399620ae9b660d56f4a848
  [1.29.5-amd64]=b11190b9dd52e473ce57f780a145fc6e2250794a2a9fed4db9b4b13043df436a5fc66c077f1eb4808761764066a1936da27660c62d02ab5925b264f3f7caf7b5
  [1.29.5-arm64]=7cb476a57076775faec1ef6ea264bd3bb954432da0166b93c92f517869bceb51336121b4ec050bef5e5a5a1ca4dfbf3d73d56fd90acc56c90c09ed064eb92d7a
  [1.31.0-amd64]=5d96ae284610863ce5974e030aecd2eaad693f3210103ca778107aa0ea00f6f1d0a7b1b34aa74d7257cb0d7f713c2da365beba89b1d60823ce56c7b84b935423
  [1.31.0-arm64]=72f5c8fd615c9db62eeb66e30edfda0f3879bffa3577c5776ec83363c018d7f51c174ac5ea807414072a21f8151a7bdf9826f414543f690686550e49db202ca0
  [1.34.1-amd64]=c5e7c237ae18a8c65d0df1214b864ecd19aa9ff4f1383dbd477c202546d778c0f74efe15750ec38f57d8de26ba17cd62f404446cdd3c975399a5d4589de35cdd
  [1.34.1-arm64]=bf13d2456183e66d084e28e1c9eed6a408fb77a06d8d1fd0461a7d9bc0c90b63d29ea67870b28f80d1f992acb026007d6f43987753c859c81d6a78bc1ca2c903
  [1.35.0-amd64]=130369c16f076e724d089189afaede960316f5f5dea6cf57be7a4fc6f09c77342893192509790e4056e116e232dff832ed863f5bd55dcb55d38f3ab834828a11
  [1.35.0-arm64]=e53e2b88398f5b9503e3f074d82a2dcb090c708b34940848607ce658138a5d4a25962e042ab683ccc026a8a6c90c0be7f658e42dde0887369d73c3b68e2fc86c
  [1.36.2-amd64]=ea743186c8a799f5cf8faf16969f86189d003cb7d130e0ac4b58789f1e5748dcf30ebe91c837a10d5ac415383da3e10b9e64d65785c938c23e739781cfb76f08
  [1.36.2-arm64]=2d72ee985a8e262a3c57dc9f7f0fd891f6a8c7bf7ebaa2db6dc6d8eac8ae28181afe51c1f368b67756cdb40b10de9b205609e1726e5f27f7c6d824dd9c6649ac
)

download_directory="${CI_SCRATCH}/downloads"
mkdir -p "${CI_TOOLS}/bin" "${download_directory}" "${HELM_PLUGINS}"

# fetch <url> <file> <algorithm> <expected digest>
fetch() {
  local url="$1" file="$2" algorithm="$3" expected="$4"
  if ! curl -fsSL --retry 5 --retry-delay 3 --retry-all-errors -o "${file}" "${url}"; then
    echo "tools: could not download ${url}" >&2
    exit 1
  fi
  if ! printf '%s  %s\n' "${expected}" "${file}" | "${algorithm}sum" --check --quiet -; then
    echo "tools: ${url} does not match its pinned ${algorithm} digest" >&2
    exit 1
  fi
}

installed() {
  [[ -x "${CI_TOOLS}/bin/$1" ]]
}

if ! installed helm; then
  fetch "https://get.helm.sh/helm-${HELM_VERSION}-linux-${architecture}.tar.gz" \
    "${download_directory}/helm.tar.gz" sha256 "${sha256[helm-${architecture}]}"
  tar -xzf "${download_directory}/helm.tar.gz" -C "${download_directory}" "linux-${architecture}/helm"
  install -m 0755 "${download_directory}/linux-${architecture}/helm" "${CI_TOOLS}/bin/helm"
fi

if [[ ! -x "${HELM_PLUGINS}/unittest/untt" ]]; then
  fetch "https://github.com/helm-unittest/helm-unittest/releases/download/v${HELM_UNITTEST_VERSION}/helm-unittest-linux-${architecture}-${HELM_UNITTEST_VERSION}.tgz" \
    "${download_directory}/helm-unittest.tgz" sha256 "${sha256[helm-unittest-${architecture}]}"
  mkdir -p "${HELM_PLUGINS}/unittest"
  tar -xzf "${download_directory}/helm-unittest.tgz" -C "${HELM_PLUGINS}/unittest" plugin.yaml untt
  chmod 0755 "${HELM_PLUGINS}/unittest/untt"
fi

if ! installed kubeconform; then
  fetch "https://github.com/yannh/kubeconform/releases/download/${KUBECONFORM_VERSION}/kubeconform-linux-${architecture}.tar.gz" \
    "${download_directory}/kubeconform.tar.gz" sha256 "${sha256[kubeconform-${architecture}]}"
  tar -xzf "${download_directory}/kubeconform.tar.gz" -C "${CI_TOOLS}/bin" kubeconform
fi

if ! installed yq; then
  fetch "https://github.com/mikefarah/yq/releases/download/${YQ_VERSION}/yq_linux_${architecture}" \
    "${CI_TOOLS}/bin/yq" sha256 "${sha256[yq-${architecture}]}"
  chmod 0755 "${CI_TOOLS}/bin/yq"
fi

if ! installed jq; then
  fetch "https://github.com/jqlang/jq/releases/download/jq-${JQ_VERSION}/jq-linux-${architecture}" \
    "${CI_TOOLS}/bin/jq" sha256 "${sha256[jq-${architecture}]}"
  chmod 0755 "${CI_TOOLS}/bin/jq"
fi

if ! installed shellcheck; then
  shellcheck_architecture=x86_64
  [[ "${architecture}" == arm64 ]] && shellcheck_architecture=aarch64
  fetch "https://github.com/koalaman/shellcheck/releases/download/${SHELLCHECK_VERSION}/shellcheck-${SHELLCHECK_VERSION}.linux.${shellcheck_architecture}.tar.xz" \
    "${download_directory}/shellcheck.tar.xz" sha256 "${sha256[shellcheck-${architecture}]}"
  tar -xJf "${download_directory}/shellcheck.tar.xz" -C "${download_directory}"
  install -m 0755 "${download_directory}/shellcheck-${SHELLCHECK_VERSION}/shellcheck" "${CI_TOOLS}/bin/shellcheck"
fi

if ! installed gitleaks; then
  gitleaks_architecture=x64
  [[ "${architecture}" == arm64 ]] && gitleaks_architecture=arm64
  fetch "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_${gitleaks_architecture}.tar.gz" \
    "${download_directory}/gitleaks.tar.gz" sha256 "${sha256[gitleaks-${architecture}]}"
  tar -xzf "${download_directory}/gitleaks.tar.gz" -C "${CI_TOOLS}/bin" gitleaks
fi

if ! installed trivy; then
  trivy_architecture=64bit
  [[ "${architecture}" == arm64 ]] && trivy_architecture=ARM64
  fetch "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-${trivy_architecture}.tar.gz" \
    "${download_directory}/trivy.tar.gz" sha256 "${sha256[trivy-${architecture}]}"
  tar -xzf "${download_directory}/trivy.tar.gz" -C "${CI_TOOLS}/bin" trivy
fi

if ! installed crane; then
  crane_architecture=x86_64
  [[ "${architecture}" == arm64 ]] && crane_architecture=arm64
  fetch "https://github.com/google/go-containerregistry/releases/download/${CRANE_VERSION}/go-containerregistry_Linux_${crane_architecture}.tar.gz" \
    "${download_directory}/crane.tar.gz" sha256 "${sha256[crane-${architecture}]}"
  tar -xzf "${download_directory}/crane.tar.gz" -C "${CI_TOOLS}/bin" crane
fi

for envtest_version in "${ENVTEST_VERSIONS[@]}"; do
  target="${CI_TOOLS}/envtest/${envtest_version}"
  [[ -x "${target}/kube-apiserver" ]] && continue
  fetch "https://github.com/kubernetes-sigs/controller-tools/releases/download/envtest-v${envtest_version}/envtest-v${envtest_version}-linux-${architecture}.tar.gz" \
    "${download_directory}/envtest.tar.gz" sha512 "${envtest_sha512[${envtest_version}-${architecture}]}"
  mkdir -p "${target}"
  tar -xzf "${download_directory}/envtest.tar.gz" -C "${target}" --strip-components 2
done

if [[ ! -d "${CI_TOOLS}/python/yaml" ]]; then
  python3 -m pip install --quiet --disable-pip-version-check --no-cache-dir \
    --only-binary :all: --require-hashes --target "${CI_TOOLS}/python" \
    --requirement "${CI_REPOSITORY_ROOT}/ci/requirements.txt"
fi

rm -rf "${download_directory}"

helm version --short
helm unittest --help > /dev/null
kubeconform -v
yq --version
jq --version
shellcheck --version | sed -n 2p
gitleaks version
trivy --version | head -1
crane version
python3 -c 'import yaml; print("PyYAML", yaml.__version__)'
for envtest_version in "${ENVTEST_VERSIONS[@]}"; do
  "${CI_TOOLS}/envtest/${envtest_version}/kube-apiserver" --version
done
