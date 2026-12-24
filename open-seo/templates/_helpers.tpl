{{/*
Expand the name of the chart.
*/}}
{{- define "open-seo.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "open-seo.fullname" -}}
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
Name of the storage StatefulSet and Service. Kept at 52 characters or less:
the StatefulSet controller appends a hash and uses the result as a label.
*/}}
{{- define "open-seo.storageName" -}}
{{- printf "%s-storage" (include "open-seo.fullname" . | trunc 44 | trimSuffix "-") }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "open-seo.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "open-seo.labels" -}}
helm.sh/chart: {{ include "open-seo.chart" . }}
{{ include "open-seo.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels. The app and the storage share them, so every selector also
needs app.kubernetes.io/component.
*/}}
{{- define "open-seo.selectorLabels" -}}
app.kubernetes.io/name: {{ include "open-seo.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "open-seo.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "open-seo.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Image reference: repository:tag, plus the digest when there is one.
*/}}
{{- define "open-seo.image" -}}
{{- printf "%s:%s" .repository .tag }}
{{- with .digest }}@{{ . }}{{ end }}
{{- end }}

{{/*
Image of the app. All the containers of the app pod use it, except web.
*/}}
{{- define "open-seo.appImage" -}}
{{- include "open-seo.image" (dict "repository" .Values.image.repository "tag" (.Values.image.tag | default .Chart.AppVersion) "digest" .Values.image.digest) }}
{{- end }}

{{/*
Name of the Secret with the credentials: the user-provided one, or the
chart-managed Secret when they are given inline. The second one must not have
the name a user would choose: in a move to existingSecret, Helm deletes it.
*/}}
{{- define "open-seo.credentialsSecretName" -}}
{{- if .Values.credentials.existingSecret }}
{{- .Values.credentials.existingSecret }}
{{- else }}
{{- printf "%s-chart-credentials" (include "open-seo.fullname" . | trunc 45 | trimSuffix "-") }}
{{- end }}
{{- end }}

{{/*
Public URL. Sign-in works only through it, so it follows the exposed hostname.
*/}}
{{- define "open-seo.baseUrl" -}}
{{- if .Values.config.baseUrl }}
{{- .Values.config.baseUrl | trimSuffix "/" }}
{{- else if .Values.ingress.enabled }}
{{- printf "https://%s" (required "ingress.hostname is required when the ingress is enabled" .Values.ingress.hostname) }}
{{- else if .Values.httpRoute.enabled }}
{{- printf "https://%s" (first (.Values.httpRoute.hostnames | default (list "*"))) }}
{{- else }}
{{- print "http://localhost:3001" }}
{{- end }}
{{- end }}

{{/*
S3 endpoint: the bundled RustFS or the external store.
*/}}
{{- define "open-seo.s3Endpoint" -}}
{{- if .Values.rustfs.enabled }}
{{- printf "http://%s:9000" (include "open-seo.storageName" .) }}
{{- else }}
{{- .Values.objectStorage.endpointUrl | trimSuffix "/" }}
{{- end }}
{{- end }}

{{/*
Object storage settings, shared by runtime and init.
*/}}
{{- define "open-seo.storageEnv" -}}
- name: S3_ENDPOINT
  value: {{ include "open-seo.s3Endpoint" . | quote }}
- name: CELLD_BUCKET
  value: {{ .Values.objectStorage.bucket | quote }}
- name: AWS_REGION
  value: {{ .Values.objectStorage.region | quote }}
{{- range $key := list "AWS_ACCESS_KEY_ID" "AWS_SECRET_ACCESS_KEY" }}
- name: {{ $key }}
  valueFrom:
    secretKeyRef:
      name: {{ include "open-seo.credentialsSecretName" $ }}
      key: {{ $key }}
{{- end }}
{{- end }}

{{/*
Fail fast on settings that would only show up as a pod that never starts, or
as an installation open to anyone.
*/}}
{{- define "open-seo.validate" -}}
{{- $c := .Values.credentials }}
{{- if not $c.existingSecret }}
{{- if not (and $c.betterAuthSecret $c.accessKeyId $c.secretAccessKey) }}
{{- fail "open-seo: set credentials.existingSecret (preferred), or credentials.betterAuthSecret, credentials.accessKeyId and credentials.secretAccessKey. Create each secret with: openssl rand -hex 32" }}
{{- end }}
{{- if lt (len $c.betterAuthSecret) 32 }}
{{- fail "open-seo: credentials.betterAuthSecret must have at least 32 characters. Create it with: openssl rand -hex 32" }}
{{- end }}
{{- if lt (len $c.secretAccessKey) 8 }}
{{- fail "open-seo: credentials.secretAccessKey must have at least 8 characters. Create it with: openssl rand -hex 32" }}
{{- end }}
{{- end }}
{{- if and .Values.rustfs.enabled .Values.objectStorage.endpointUrl }}
{{- fail "open-seo: objectStorage.endpointUrl points to an external store; set rustfs.enabled=false to use it, or leave it empty to use the bundled RustFS." }}
{{- end }}
{{- if not (or .Values.rustfs.enabled .Values.objectStorage.endpointUrl) }}
{{- fail "open-seo: objectStorage.endpointUrl is required when rustfs.enabled is false, for example https://s3.us-east-1.amazonaws.com" }}
{{- end }}
{{- $baseUrl := include "open-seo.baseUrl" . }}
{{- if not (regexMatch `^(https://[A-Za-z0-9.-]+(:[0-9]+)?|http://(localhost|127\.0\.0\.1|\[::1\])(:[0-9]+)?)$` $baseUrl) }}
{{- fail (printf "open-seo: %q cannot be the public URL. Set config.baseUrl to an https origin without a path, for example https://seo.example.com (http is accepted only for localhost)." $baseUrl) }}
{{- end }}
{{- if and .Values.httpRoute.enabled (not .Values.httpRoute.parentRefs) }}
{{- fail "open-seo: httpRoute.parentRefs is required when the httpRoute is enabled" }}
{{- end }}
{{- if and (eq .Values.config.authMode "local_noauth") (or .Values.ingress.enabled .Values.httpRoute.enabled (ne .Values.service.type "ClusterIP")) (not .Values.config.allowPublicNoAuth) }}
{{- fail "open-seo: config.authMode=local_noauth makes every visitor an administrator. Use password, or set config.allowPublicNoAuth=true if something in front of OpenSEO already controls who gets in." }}
{{- end }}
{{- end }}
