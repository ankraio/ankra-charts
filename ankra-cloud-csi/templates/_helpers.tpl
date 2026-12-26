{{- define "ankra-cloud-csi.name" -}}
ankra-cloud-csi
{{- end -}}

{{- define "ankra-cloud-csi.labels" -}}
app.kubernetes.io/name: {{ include "ankra-cloud-csi.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end -}}

{{- define "ankra-cloud-csi.image" -}}
{{ .Values.image.repository }}:{{ .Values.image.tag | default .Chart.AppVersion }}
{{- end -}}

{{- define "ankra-cloud-csi.secretName" -}}
{{- if .Values.api.existingSecret -}}
{{ .Values.api.existingSecret }}
{{- else -}}
{{ include "ankra-cloud-csi.name" . }}-api
{{- end -}}
{{- end -}}

{{/* The API environment shared by the controller and the node plugin. */}}
{{- define "ankra-cloud-csi.apiEnvironment" -}}
- name: ANKRA_CLOUD_API_URL
  value: {{ required "api.url is required" .Values.api.url | quote }}
- name: ANKRA_CLOUD_TOKEN
  valueFrom:
    secretKeyRef:
      name: {{ include "ankra-cloud-csi.secretName" . }}
      key: {{ .Values.api.existingSecretKey }}
{{- if .Values.api.caBundle.existingSecret }}
- name: ANKRA_CLOUD_CA_BUNDLE
  value: /etc/ankra-cloud/ca/{{ .Values.api.caBundle.key }}
{{- end }}
{{- end -}}

{{- define "ankra-cloud-csi.caVolumeMount" -}}
{{- if .Values.api.caBundle.existingSecret }}
- name: ca-bundle
  mountPath: /etc/ankra-cloud/ca
  readOnly: true
{{- end }}
{{- end -}}

{{- define "ankra-cloud-csi.caVolume" -}}
{{- if .Values.api.caBundle.existingSecret }}
- name: ca-bundle
  secret:
    secretName: {{ .Values.api.caBundle.existingSecret }}
{{- end }}
{{- end -}}

{{/*
The controller's affinity: controller.affinity, plus a preferred podAntiAffinity on the hostname when more than one
replica runs, controller.spreadAcrossNodes is on and controller.affinity has no podAntiAffinity of its own.
*/}}
{{- define "ankra-cloud-csi.controllerAffinity" -}}
{{- $affinity := deepCopy (.Values.controller.affinity | default dict) -}}
{{- if and .Values.controller.spreadAcrossNodes (gt (int .Values.controller.replicas) 1) (not (hasKey $affinity "podAntiAffinity")) -}}
{{- $selector := dict "matchLabels" (dict "app.kubernetes.io/name" (include "ankra-cloud-csi.name" .) "app.kubernetes.io/instance" .Release.Name "app.kubernetes.io/component" "controller") -}}
{{- $term := dict "weight" 100 "podAffinityTerm" (dict "topologyKey" "kubernetes.io/hostname" "labelSelector" $selector) -}}
{{- $_ := set $affinity "podAntiAffinity" (dict "preferredDuringSchedulingIgnoredDuringExecution" (list $term)) -}}
{{- end -}}
{{- if $affinity -}}
{{- toYaml $affinity -}}
{{- end -}}
{{- end -}}

{{/* How long a controller sidecar's leader lease lasts and how long it keeps trying to renew it. */}}
{{- define "ankra-cloud-csi.leaderElectionTimings" -}}
- --leader-election-lease-duration={{ .Values.controller.leaderElection.leaseDuration }}
- --leader-election-renew-deadline={{ .Values.controller.leaderElection.renewDeadline }}
- --leader-election-retry-period={{ .Values.controller.leaderElection.retryPeriod }}
{{- end -}}
