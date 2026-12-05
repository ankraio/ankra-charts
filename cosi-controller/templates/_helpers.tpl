{{/* The objects keep the names upstream's kustomization gives them (namePrefix container-object-storage-). */}}
{{- define "cosi-controller.name" -}}
container-object-storage-controller
{{- end -}}

{{- define "cosi-controller.labels" -}}
{{ include "cosi-controller.selectorLabels" . }}
app.kubernetes.io/component: controller
app.kubernetes.io/part-of: container-object-storage-interface
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end -}}

{{- define "cosi-controller.selectorLabels" -}}
app.kubernetes.io/name: container-object-storage-interface-controller
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/* repository:tag@digest, or repository:tag when the digest is cleared. */}}
{{- define "cosi-controller.image" -}}
{{ .Values.image.repository }}:{{ .Values.image.tag | default .Chart.AppVersion }}{{ with .Values.image.digest }}@{{ . }}{{ end }}
{{- end -}}
