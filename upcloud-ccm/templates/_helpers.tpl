{{/*
Expand the name of the chart.
*/}}
{{- define "upcloud-ccm.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "upcloud-ccm.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Chart label, used for `helm.sh/chart`.
*/}}
{{- define "upcloud-ccm.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Target namespace (override > release).
*/}}
{{- define "upcloud-ccm.namespace" -}}
{{- default .Release.Namespace .Values.namespaceOverride }}
{{- end }}

{{/*
Selector labels — must remain stable across upgrades to avoid orphaning pods.
*/}}
{{- define "upcloud-ccm.selectorLabels" -}}
app.kubernetes.io/name: {{ include "upcloud-ccm.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Common labels stamped onto every resource.
*/}}
{{- define "upcloud-ccm.labels" -}}
helm.sh/chart: {{ include "upcloud-ccm.chart" . }}
{{ include "upcloud-ccm.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/component: cloud-controller-manager
app.kubernetes.io/part-of: upcloud-charts
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
Common annotations.
*/}}
{{- define "upcloud-ccm.annotations" -}}
{{- with .Values.commonAnnotations }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
ServiceAccount name resolver.
*/}}
{{- define "upcloud-ccm.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "upcloud-ccm.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "cloud-controller-manager" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Resolve the Secret name holding UpCloud credentials.
Returns `existingSecret` when set, otherwise the chart-managed Secret name.
*/}}
{{- define "upcloud-ccm.secretName" -}}
{{- if .Values.credentials.existingSecret }}
{{- .Values.credentials.existingSecret }}
{{- else }}
{{- printf "%s-credentials" (include "upcloud-ccm.fullname" .) }}
{{- end }}
{{- end }}

{{/*
Image tag fallback to .Chart.AppVersion.
*/}}
{{- define "upcloud-ccm.imageTag" -}}
{{- if and .Values.images.ccm.tag (ne .Values.images.ccm.tag "") }}
{{- .Values.images.ccm.tag }}
{{- else }}
{{- .Chart.AppVersion }}
{{- end }}
{{- end }}

{{/*
Image reference. Uses digest when set, falls back to tag.
Honors `global.imageRegistry` override.
Usage: {{ include "upcloud-ccm.image" (dict "image" .Values.images.ccm "context" .) }}
*/}}
{{- define "upcloud-ccm.image" -}}
{{- $img := .image -}}
{{- $ctx := .context -}}
{{- $registry := default $img.registry $ctx.Values.global.imageRegistry -}}
{{- if $img.digest -}}
{{- printf "%s/%s@%s" $registry $img.repository $img.digest -}}
{{- else -}}
{{- $tag := $img.tag -}}
{{- if not $tag -}}
{{- $tag = $ctx.Chart.AppVersion -}}
{{- end -}}
{{- printf "%s/%s:%s" $registry $img.repository $tag -}}
{{- end -}}
{{- end }}

{{/*
Merge chart-level and global image pull secrets into a single list.
*/}}
{{- define "upcloud-ccm.imagePullSecrets" -}}
{{- $secrets := concat (default (list) .Values.imagePullSecrets) (default (list) .Values.global.imagePullSecrets) -}}
{{- if $secrets }}
imagePullSecrets:
{{- range $secrets }}
  - {{ if kindIs "map" . }}{{ toYaml . | nindent 4 | trim }}{{ else }}name: {{ . }}{{ end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
True ("true") when images.ccm points at UpCloud's stock build rather than
Ankra's patched one. Matches the repository by suffix so a mirror of stock
(`mirror/upcloudltd/cloud-controller-manager`) counts as stock too.
*/}}
{{- define "upcloud-ccm.isStockImage" -}}
{{- if hasSuffix "upcloudltd/cloud-controller-manager" .Values.images.ccm.repository -}}true{{- end -}}
{{- end }}

{{/*
Names of the environment variables set in `extraEnv`, so a chart-managed
variable of the same name is not rendered twice (a duplicate env name breaks
the strategic merge patch on upgrade).
*/}}
{{- define "upcloud-ccm.extraEnvNames" -}}
{{- $names := list -}}
{{- range .Values.extraEnv -}}
{{- if kindIs "map" . -}}{{- $names = append $names (toString .name) -}}{{- end -}}
{{- end -}}
{{- join "," $names -}}
{{- end }}

{{/*
UpCloud API credential env vars. The controller reads UPCLOUD_API_TOKEN,
UPCLOUD_API_USER and UPCLOUD_API_PASSWORD (internal/cloud/config.go) and
prefers the token when it is set.

- Chart-managed Secret: only the keys the chart wrote are referenced.
- existingSecret: all three are referenced with `optional: true`, so a
  Secret carrying a token, or a username and password, both work.
A name already present in `extraEnv` is skipped.
*/}}
{{- define "upcloud-ccm.credentialsEnv" -}}
{{- $existing := splitList "," (include "upcloud-ccm.extraEnvNames" .) -}}
{{- $secret := include "upcloud-ccm.secretName" . -}}
{{- $c := .Values.credentials -}}
{{- $optional := not $c.create -}}
{{- $entries := list -}}
{{- if or $optional $c.token -}}
{{- $entries = append $entries (list "UPCLOUD_API_TOKEN" $c.tokenKey) -}}
{{- end -}}
{{- if or $optional (and $c.username $c.password) -}}
{{- $entries = append $entries (list "UPCLOUD_API_USER" $c.usernameKey) -}}
{{- $entries = append $entries (list "UPCLOUD_API_PASSWORD" $c.passwordKey) -}}
{{- end -}}
{{- range $entries }}
{{- if not (has (index . 0) $existing) }}
- name: {{ index . 0 }}
  valueFrom:
    secretKeyRef:
      name: {{ $secret }}
      key: {{ index . 1 }}
      {{- if $optional }}
      optional: true
      {{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Namespaces the metrics reader token Secret must exist in: one per enabled
monitor, since a monitor's `authorization` Secret is read from its own
namespace.
*/}}
{{- define "upcloud-ccm.metricsReaderNamespaces" -}}
{{- $ns := include "upcloud-ccm.namespace" . -}}
{{- $list := list -}}
{{- if and .Values.metrics.serviceMonitor.enabled (not .Values.metrics.serviceMonitor.authorization) -}}
{{- $list = append $list (default $ns .Values.metrics.serviceMonitor.namespace) -}}
{{- end -}}
{{- if and .Values.metrics.podMonitor.enabled (not .Values.metrics.podMonitor.authorization) (not (dig "name" "" .Values.metrics.podMonitor.bearerTokenSecret)) -}}
{{- $list = append $list (default $ns .Values.metrics.podMonitor.namespace) -}}
{{- end -}}
{{- join "," ($list | uniq) -}}
{{- end }}

{{/*
True when the chart renders the metrics reader (ServiceAccount, token Secret,
ClusterRole on /metrics) for at least one monitor.
*/}}
{{- define "upcloud-ccm.metricsReaderEnabled" -}}
{{- if and .Values.rbac.create .Values.metrics.reader.create (include "upcloud-ccm.metricsReaderNamespaces" .) -}}true{{- end -}}
{{- end }}

{{- define "upcloud-ccm.metricsReaderName" -}}
{{- printf "%s-metrics-reader" (include "upcloud-ccm.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end }}

{{/*
Validate required values. Called at the top of every template that depends on them.
*/}}
{{- define "upcloud-ccm.validate" -}}
{{- if not .Values.ccmConfig.clusterID }}
{{- fail "ccmConfig.clusterID is required. Generate one with `uuidgen` and pin it in your values." }}
{{- end }}
{{- if and .Values.credentials.create .Values.credentials.existingSecret }}
{{- fail "credentials.create and credentials.existingSecret are mutually exclusive." }}
{{- end }}
{{- if and .Values.credentials.create (not .Values.credentials.token) (or (not .Values.credentials.username) (not .Values.credentials.password)) }}
{{- fail "credentials.create=true requires credentials.token, or both credentials.username and credentials.password." }}
{{- end }}
{{- if and (eq (toString .Values.ccmConfig.loadBalancerBackendAddressSource) "private-network") (include "upcloud-ccm.isStockImage" .) }}
{{- fail (printf "ccmConfig.loadBalancerBackendAddressSource=private-network needs Ankra's patched CCM build, but images.ccm.repository is the stock upstream image (%s). Stock ignores the key: the Service gets an EXTERNAL-IP and the load balancer serves 503. Use the chart's default image (ghcr.io/ankraio/images/upcloud-cloud-controller-manager) or set loadBalancerBackendAddressSource=node-internal-ip." .Values.images.ccm.repository) }}
{{- end }}
{{- if and (include "upcloud-ccm.isStockImage" .) (has (toString .Values.images.ccm.digest) (list "sha256:e637c76498afa341805ec8fb19a564a00d3c5e76ca034646228f70567f2af7ce" "sha256:f2cc871ea170395f9f1c73b7c66d004df08ab2e6f7c4246591211fad82401d8d")) }}
{{- fail "images.ccm.repository is the stock upstream image but images.ccm.digest is still the chart's default, which is the digest of Ankra's patched build and does not exist in the stock repository. Set images.ccm.digest to the stock digest, or clear it to pull by images.ccm.tag." }}
{{- end }}
{{- end }}
