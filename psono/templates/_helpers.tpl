{{/* vim: set filetype=mustache: */}}
{{/*
Expand the name of the chart.
*/}}
{{- define "psono.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "psono.fullname" -}}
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
Create chart name and version as used by the chart label.
*/}}
{{- define "psono.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "psono.labels" -}}
helm.sh/chart: {{ include "psono.chart" . }}
{{ include "psono.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "psono.selectorLabels" -}}
app.kubernetes.io/name: {{ include "psono.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Ingress host: the hostname part of base_url (scheme and trailing slash stripped).
*/}}
{{- define "psono.ingressHost" -}}
{{- .Values.base_url | trimPrefix "http://" | trimPrefix "https://" | trimSuffix "/" }}
{{- end }}

{{/*
Server name
*/}}
{{- define "server.fullname" -}}
{{- printf "%s-server" (include "psono.fullname" .) }}
{{- end }}

{{/*
Server labels
*/}}
{{- define "server.labels" -}}
{{- include "psono.labels" . }}
app.kubernetes.io/layer: server
{{- end }}

{{/*
Server selector labels
*/}}
{{- define "server.selectorLabels" -}}
{{- include "psono.selectorLabels" . }}
app.kubernetes.io/layer: server
{{- end }}

{{/*
Create the name of the service account for the server to use
*/}}
{{- define "server.serviceAccountName" -}}
{{- if .Values.server.serviceAccount.create }}
{{- default (include "server.fullname" .) .Values.server.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.server.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Webclient name
*/}}
{{- define "webclient.fullname" -}}
{{- printf "%s-webclient" (include "psono.fullname" .) }}
{{- end }}

{{/*
Webclient labels
*/}}
{{- define "webclient.labels" -}}
{{- include "psono.labels" . }}
app.kubernetes.io/layer: webclient
{{- end }}

{{/*
Webclient selector labels
*/}}
{{- define "webclient.selectorLabels" -}}
{{- include "psono.selectorLabels" . }}
app.kubernetes.io/layer: webclient
{{- end }}

{{/*
Create the name of the service account for the server to use
*/}}
{{- define "webclient.serviceAccountName" -}}
{{- if .Values.webclient.serviceAccount.create }}
{{- default (include "webclient.fullname" .) .Values.webclient.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.webclient.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
adminClient name
*/}}
{{- define "adminClient.fullname" -}}
{{- printf "%s-admin" (include "psono.fullname" .) }}
{{- end }}

{{/*
adminClient labels
*/}}
{{- define "adminClient.labels" -}}
{{ include "psono.labels" . }}
app.kubernetes.io/layer: admin
{{- end }}

{{/*
adminClient selector labels
*/}}
{{- define "adminClient.selectorLabels" -}}
{{- include "psono.selectorLabels" . }}
app.kubernetes.io/layer: admin
{{- end }}

{{/*
Create the name of the service account for the admin client to use
*/}}
{{- define "adminClient.serviceAccountName" -}}
{{- if .Values.adminClient.serviceAccount.create }}
{{- default (include "adminClient.fullname" .) .Values.adminClient.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.adminClient.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Image reference for one component's image block: repository:tag@digest when a
digest is set (the runtime pulls by digest; the tag stays for readability),
repository:tag otherwise.
Usage: include "psono.image" .Values.server.image
*/}}
{{- define "psono.image" -}}
{{- $tag := toString (default "" .tag) -}}
{{- if .digest -}}
{{- if $tag -}}
{{- printf "%s:%s@%s" .repository $tag .digest -}}
{{- else -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}
{{- else -}}
{{- printf "%s:%s" .repository $tag -}}
{{- end -}}
{{- end }}

{{/*
base_url without a trailing slash.
*/}}
{{- define "psono.baseUrl" -}}
{{- trimSuffix "/" .Values.base_url -}}
{{- end }}

{{/*
The hostname of base_url, without scheme, port or path.
*/}}
{{- define "psono.publicHostname" -}}
{{- $host := include "psono.ingressHost" . | splitList "/" | first | default "" -}}
{{- regexReplaceAll ":[0-9]+$" $host "" -}}
{{- end }}

{{/*
PSONO_ALLOWED_HOSTS: server.allowed_hosts when set, the hostname of base_url
otherwise.
*/}}
{{- define "server.allowedHosts" -}}
{{- if .Values.server.allowed_hosts -}}
{{- .Values.server.allowed_hosts -}}
{{- else -}}
{{- include "psono.publicHostname" . -}}
{{- end -}}
{{- end }}

{{/*
"true" when the server has an email (SMTP) Secret configured.
*/}}
{{- define "psono.emailConfigured" -}}
{{- if .Values.server.email_secret_name }}true{{ end -}}
{{- end }}

{{/*
nginx.conf for the web and admin clients: unprivileged (no user directive,
listens on containerPort, pid and temp files under /tmp), logs to the
container's stdout/stderr. It replaces the image's nginx.conf and
conf.d/default.conf, so the read-only root filesystem holds.
Usage: include "psono.nginxConf" (dict "port" 8080 "tryFiles" "")
*/}}
{{- define "psono.nginxConf" -}}
worker_processes  1;
pid        /tmp/nginx.pid;
error_log  /dev/stderr warn;

events {
    worker_connections  1024;
}

http {
    include       /etc/nginx/mime.types;
    default_type  application/octet-stream;
    access_log    /dev/stdout;
    server_tokens off;
    sendfile      on;
    keepalive_timeout  65;

    client_body_temp_path /tmp/client_temp;
    proxy_temp_path       /tmp/proxy_temp;
    fastcgi_temp_path     /tmp/fastcgi_temp;
    uwsgi_temp_path       /tmp/uwsgi_temp;
    scgi_temp_path        /tmp/scgi_temp;

    server {
        listen       {{ .port }};
        server_name  localhost;

        location / {
            root   /usr/share/nginx/html;
            index  index.html index.htm;
            {{- if .tryFiles }}
            try_files {{ .tryFiles }};
            {{- end }}
        }

        error_page   500 502 503 504  /50x.html;
        location = /50x.html {
            root   /usr/share/nginx/html;
        }
    }
}
{{- end }}
