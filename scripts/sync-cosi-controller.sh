#!/usr/bin/env bash
# sync-cosi-controller.sh - Vendor the Container Object Storage Interface (COSI)
# CRDs and the controller's RBAC rules into cosi-controller/ from an upstream
# release tag of kubernetes-sigs/container-object-storage-interface, and pin the
# controller image that release published by digest.
# Idempotent: re-running with the same tag produces no git diff.
#
# Usage:
#   ./scripts/sync-cosi-controller.sh v0.2.2
#
# Upstream publishes no Helm chart, only a kustomization (the repository root)
# that installs the CRDs and the controller. What this takes from it:
#   templates/objectstorage.k8s.io_*.yaml
#                the CRDs under client/config/crd, verbatim, plus the
#                annotations the root kustomization's commonAnnotations add
#                (api-approved.kubernetes.io among them: the apiserver refuses
#                a CRD in a *.k8s.io group without it) and
#                helm.sh/resource-policy: keep, so uninstalling the release
#                never deletes the CRDs and with them every BucketClaim, Bucket
#                and BucketAccess on the cluster
#   templates/_upstream-rbac.tpl
#                the rules of the controller's ClusterRole and of its leader
#                election Role (controller/resources/rbac.yaml), verbatim, as
#                named templates the chart's own rbac.yaml includes
#   values.yaml  image.tag is the tag and image.digest the digest the tag
#                resolves to on registry.k8s.io now. Upstream's kustomization
#                names a staging build (gcr.io/k8s-staging-sig-storage); the
#                release's promoted build is registry.k8s.io/sig-storage.
#   Chart.yaml   version is the tag without the v, appVersion is the tag, and
#                the artifacthub.io/images entry names the pinned image
# The Deployment, ServiceAccount and bindings are the chart's own templates
# (non-root, read-only root file system, no capabilities, requests and limits),
# so the script refuses an upstream controller whose shape they no longer match:
# another container, arguments other than --v, an environment, volumes, ports or
# other RBAC objects. A file carrying Helm template syntax is refused rather than
# escaped. So is a tag whose image digest cannot be resolved: the sync fails
# instead of pinning by tag. Any of those needs a person to look.
#
# Tools required: bash 4+, curl, jq, python3.
set -euo pipefail
IFS=$'\n\t'

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <COSI release tag, e.g. v0.2.2>" >&2
  exit 1
fi

tag="$1"
if [[ ! "${tag}" =~ ^v([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
  echo "${tag} is not a release tag of the form v<major>.<minor>.<patch>" >&2
  exit 1
fi
chart_version="${BASH_REMATCH[1]}"
repository="kubernetes-sigs/container-object-storage-interface"
image_repository="registry.k8s.io/sig-storage/objectstorage-controller"
crd_path="client/config/crd"
repository_root="$(cd "$(dirname "$0")/.." && pwd)"
chart_directory="${repository_root}/cosi-controller"

for required_file in Chart.yaml values.yaml; do
  if [[ ! -f "${chart_directory}/${required_file}" ]]; then
    echo "${chart_directory}/${required_file} is missing" >&2
    exit 1
  fi
done

scratch="$(mktemp -d)"
trap 'rm -rf "${scratch}"' EXIT

# GITHUB_TOKEN is optional; it spares CI the shared runner rate limit.
download_arguments=(-fsSL --retry 3 --retry-delay 2)
if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  download_arguments+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
fi

listing="$(curl "${download_arguments[@]}" "https://api.github.com/repos/${repository}/contents/${crd_path}?ref=${tag}")"
mapfile -t crd_files < <(jq -r '.[] | select(.type == "file") | select(.name | endswith(".yaml")) | .name' <<< "${listing}")
if [[ "${#crd_files[@]}" -eq 0 ]]; then
  echo "no CRD files under ${crd_path} at ${tag}" >&2
  exit 1
fi

upstream_files=(
  kustomization.yaml
  controller/kustomization.yaml
  controller/resources/deployment.yaml
  controller/resources/rbac.yaml
)
for crd_file in "${crd_files[@]}"; do
  upstream_files+=("${crd_path}/${crd_file}")
done
for upstream_file in "${upstream_files[@]}"; do
  mkdir -p "${scratch}/upstream/$(dirname "${upstream_file}")"
  curl "${download_arguments[@]}" "https://raw.githubusercontent.com/${repository}/${tag}/${upstream_file}" \
    -o "${scratch}/upstream/${upstream_file}"
done

# The digest the tag points at on registry.k8s.io right now: the multi-arch
# index, read from the registry's Docker-Content-Digest header. registry.k8s.io
# redirects to the backing registry, so the last header wins.
image_digest="$(curl -fsSIL --retry 3 --retry-delay 2 \
  -H "Accept: application/vnd.oci.image.index.v1+json" \
  -H "Accept: application/vnd.docker.distribution.manifest.list.v2+json" \
  -H "Accept: application/vnd.oci.image.manifest.v1+json" \
  -H "Accept: application/vnd.docker.distribution.manifest.v2+json" \
  "https://registry.k8s.io/v2/${image_repository#registry.k8s.io/}/manifests/${tag}" \
  | tr -d '\r' | awk 'tolower($1) == "docker-content-digest:" { digest = $2 } END { print digest }')"
if [[ ! "${image_digest}" =~ ^sha256:[0-9a-f]{64}$ ]]; then
  echo "could not resolve the digest of ${image_repository}:${tag} (got '${image_digest}'); refusing to pin by tag" >&2
  exit 1
fi

python3 -I - "${scratch}/upstream" "${chart_directory}" "${tag}" "${chart_version}" "${repository}" \
  "${image_repository}" "${image_digest}" "${crd_path}" <<'VENDOR'
import pathlib
import re
import sys

upstream, target, tag, chart_version, repository, image_repository, image_digest, crd_path = sys.argv[1:9]
upstream = pathlib.Path(upstream)
target = pathlib.Path(target)
templates = target / "templates"


def fail(message):
    raise SystemExit(f"{repository}@{tag}: {message}")


def read(relative):
    text = (upstream / relative).read_text(encoding="utf-8")
    if "{{" in text:
        fail(f"{relative} carries Helm template syntax; refusing to vendor it verbatim")
    return text


def top_level_block(text, key):
    """The indented lines under a top-level key, without the key."""
    match = re.search(rf"^{re.escape(key)}:[ \t]*\n((?:[ \t]+.*\n?|[ \t]*\n)*)", text, flags=re.MULTILINE)
    if not match:
        return None
    return match.group(1).rstrip("\n").splitlines()


def list_items(lines, what):
    items = []
    for line in lines:
        if not line.strip():
            continue
        match = re.fullmatch(r"\s+- (\S+)\s*", line)
        if not match:
            fail(f"{what}: cannot read {line!r}")
        items.append(match.group(1))
    return items


def documents(text):
    return [part for part in re.split(r"^---[ \t]*$", text, flags=re.MULTILINE) if part.strip()]


def kind_and_name(document):
    kind = re.search(r"^kind: (\S+)$", document, flags=re.MULTILINE)
    name = re.search(r"^metadata:\n(?:  .*\n)*?  name: (\S+)$", document, flags=re.MULTILINE)
    if not kind or not name:
        fail(f"an object without kind or metadata.name:\n{document}")
    return kind.group(1), name.group(1)


# The root kustomization: the CRDs, the controller, and the annotations it puts
# on every object. Anything else in it is a shape this script does not know.
root = read("kustomization.yaml")
root_keys = set(re.findall(r"^([A-Za-z][A-Za-z0-9]*):", root, flags=re.MULTILINE))
if root_keys != {"apiVersion", "kind", "commonAnnotations", "resources"}:
    fail(f"kustomization.yaml has the top-level keys {sorted(root_keys)}; expected apiVersion, kind, commonAnnotations, resources")
crd_files = sorted(path.name for path in (upstream / crd_path).glob("*.yaml"))
expected_resources = {f"{crd_path}/{name}" for name in crd_files} | {"controller"}
resources = set(list_items(top_level_block(root, "resources"), "kustomization.yaml resources"))
if resources != expected_resources:
    fail(f"kustomization.yaml installs {sorted(resources)}, not the CRDs under {crd_path} and controller")
common_annotations = []
for line in top_level_block(root, "commonAnnotations"):
    if not line.strip():
        continue
    match = re.fullmatch(r"  ([A-Za-z0-9./-]+): (\S.*)", line)
    if not match:
        fail(f"kustomization.yaml commonAnnotations: cannot read {line!r}")
    common_annotations.append((match.group(1), match.group(2).rstrip()))
if "api-approved.kubernetes.io" not in dict(common_annotations):
    fail("kustomization.yaml no longer adds api-approved.kubernetes.io; the CRDs need it in a *.k8s.io group")

# The controller kustomization and the Deployment the chart's own template
# replaces: refuse anything the template does not carry.
controller = read("controller/kustomization.yaml")
if not re.search(r"^namePrefix: container-object-storage-$", controller, flags=re.MULTILINE):
    fail("controller/kustomization.yaml no longer prefixes names with container-object-storage-")
controller_resources = set(list_items(top_level_block(controller, "resources"), "controller/kustomization.yaml resources"))
if controller_resources != {"resources/deployment.yaml", "resources/namespace.yaml", "resources/rbac.yaml", "resources/sa.yaml"}:
    fail(f"controller/kustomization.yaml installs {sorted(controller_resources)}")

deployment = read("controller/resources/deployment.yaml")
if len(re.findall(r"^\s+- name: ", deployment, flags=re.MULTILINE)) != 1:
    fail("the controller Deployment no longer has exactly one container")
if not re.search(r"^\s+- name: objectstorage-controller$", deployment, flags=re.MULTILINE):
    fail("the controller container is no longer named objectstorage-controller")
image = re.search(r"^\s+image: (\S+)$", deployment, flags=re.MULTILINE)
if not image or image.group(1).rsplit("/", 1)[-1].split(":", 1)[0] != image_repository.rsplit("/", 1)[-1]:
    fail(f"the controller Deployment no longer runs an {image_repository.rsplit('/', 1)[-1]} image")
if not re.search(r"^\s+serviceAccountName: controller-sa$", deployment, flags=re.MULTILINE):
    fail("the controller Deployment no longer runs as controller-sa")
arguments = re.search(r"^(\s+)args:\n((?:\1  - .*\n?)+)", deployment, flags=re.MULTILINE)
if not arguments:
    fail("the controller Deployment no longer passes args")
for argument in list_items(arguments.group(2).splitlines(), "controller args"):
    if not re.fullmatch(r'"?--v=[0-9]+"?', argument):
        fail(f"the controller takes the argument {argument}, which the chart's Deployment does not pass")
for key in ("command", "env", "envFrom", "volumes", "volumeMounts", "ports", "livenessProbe", "readinessProbe"):
    if re.search(rf"^\s+{key}:", deployment, flags=re.MULTILINE):
        fail(f"the controller Deployment now sets {key}, which the chart's Deployment does not")

# The RBAC rules, verbatim.
rbac = {kind_and_name(document): document for document in documents(read("controller/resources/rbac.yaml"))}
expected_rbac = {
    ("ClusterRole", "controller-role"),
    ("ClusterRoleBinding", "controller"),
    ("Role", "controller"),
    ("RoleBinding", "controller"),
}
if set(rbac) != expected_rbac:
    fail(f"controller/resources/rbac.yaml holds {sorted(rbac)}, not {sorted(expected_rbac)}")
for binding, role_kind, role_name in (("ClusterRoleBinding", "ClusterRole", "controller-role"), ("RoleBinding", "Role", "controller")):
    document = rbac[(binding, "controller")]
    if not re.search(rf"^roleRef:\n(?:  .*\n)*?  kind: {role_kind}$", document, flags=re.MULTILINE) \
            or not re.search(rf"^roleRef:\n(?:  .*\n)*?  name: {role_name}$", document, flags=re.MULTILINE):
        fail(f"the {binding} no longer binds the {role_kind} {role_name}")
    if not re.search(r"^subjects:\n(?:  .*\n)*?    name: controller-sa$", document, flags=re.MULTILINE):
        fail(f"the {binding} no longer binds controller-sa")


def rules(document, what):
    block = top_level_block(document, "rules")
    if not block:
        fail(f"the {what} has no rules")
    if any(line.strip() and not line.startswith("  ") for line in block):
        fail(f"the {what} rules are not indented as expected")
    return "\n".join(line[2:] for line in block).strip("\n")


rules_template = (
    "{{/*\n"
    f"Generated by scripts/sync-cosi-controller.sh from {repository}\n"
    f"controller/resources/rbac.yaml at {tag}: the rules of the controller's ClusterRole and of its\n"
    "leader election Role, verbatim. Do not edit; re-run the script.\n"
    "*/}}\n"
    '{{- define "cosi-controller.upstreamClusterRoleRules" -}}\n'
    f"{rules(rbac[('ClusterRole', 'controller-role')], 'ClusterRole')}\n"
    "{{- end -}}\n"
    "\n"
    '{{- define "cosi-controller.upstreamLeaderElectionRules" -}}\n'
    f"{rules(rbac[('Role', 'controller')], 'Role')}\n"
    "{{- end -}}\n"
)

# The CRDs, verbatim, with the kustomization's annotations and keep.
keep = ("helm.sh/resource-policy", "keep")
crds = {}
for name in crd_files:
    text = read(f"{crd_path}/{name}")
    if len(documents(text)) != 1:
        fail(f"{name} holds more than one object")
    if not re.search(r"^kind: CustomResourceDefinition$", text, flags=re.MULTILINE):
        fail(f"{name} is not a CustomResourceDefinition")
    if not re.search(r"^  group: objectstorage\.k8s\.io$", text, flags=re.MULTILINE):
        fail(f"{name} is not in the objectstorage.k8s.io group")
    match = re.search(r"^metadata:\n  annotations:\n((?:    .*\n)*)", text, flags=re.MULTILINE)
    if not match:
        fail(f"{name} has no metadata.annotations to add to")
    present = dict(re.findall(r"^    ([A-Za-z0-9./-]+): (.*)$", match.group(1), flags=re.MULTILINE))
    added = ""
    for key, value in [keep, *common_annotations]:
        if key in present:
            if present[key] != value:
                fail(f"{name} sets {key} to {present[key]}, the kustomization to {value}")
            continue
        added += f"    {key}: {value}\n"
    crds[name] = text[: match.start(1)] + added + text[match.start(1):]

for stale in templates.glob("objectstorage.k8s.io_*.yaml"):
    stale.unlink()
templates.mkdir(parents=True, exist_ok=True)
for name, text in crds.items():
    (templates / name).write_text(text, encoding="utf-8")
(templates / "_upstream-rbac.tpl").write_text(rules_template, encoding="utf-8")


def replace_once(text, pattern, replacement, what):
    updated, count = re.subn(pattern, replacement, text, count=1, flags=re.MULTILINE)
    if count != 1:
        raise SystemExit(f"{what}: the chart no longer matches {pattern!r}")
    return updated


values_path = target / "values.yaml"
values = values_path.read_text(encoding="utf-8")
values = replace_once(values, r'^(image:\n(?:  .*\n|\s*\n)*?  tag:) .*$', rf'\g<1> "{tag}"', "values.yaml image.tag")
values = replace_once(values, r'^(image:\n(?:  .*\n|\s*\n)*?  digest:) .*$', rf'\g<1> "{image_digest}"', "values.yaml image.digest")
values = replace_once(values, r'^(image:\n(?:  .*\n|\s*\n)*?  repository:) .*$', rf"\g<1> {image_repository}", "values.yaml image.repository")
values_path.write_text(values, encoding="utf-8")

chart_path = target / "Chart.yaml"
chart = chart_path.read_text(encoding="utf-8")
chart = replace_once(chart, r"^version: .*$", f"version: {chart_version}", "Chart.yaml version")
chart = replace_once(chart, r"^appVersion: .*$", f'appVersion: "{tag}"', "Chart.yaml appVersion")
chart = replace_once(
    chart,
    rf"^(      image: ){re.escape(image_repository)}:.*$",
    rf"\g<1>{image_repository}:{tag}@{image_digest}",
    "Chart.yaml artifacthub.io/images",
)
chart_path.write_text(chart, encoding="utf-8")

print(f"vendored {len(crds)} CRDs and the controller RBAC rules from {repository}@{tag} into cosi-controller/ "
      f"as chart {chart_version}, image {image_repository}:{tag}@{image_digest}")
VENDOR
