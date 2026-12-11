{{/*
Expand the name of the chart.
*/}}
{{- define "dumpscript.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "dumpscript.fullname" -}}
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
{{- define "dumpscript.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "dumpscript.labels" -}}
helm.sh/chart: {{ include "dumpscript.chart" . }}
{{ include "dumpscript.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "dumpscript.selectorLabels" -}}
app.kubernetes.io/name: {{ include "dumpscript.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "dumpscript.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "dumpscript.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Fail fast on unsafe or inconsistent values.
*/}}
{{- define "dumpscript.validate" -}}
{{- if not .Values.allowInlineCredentials }}
{{- range $i, $db := .Values.databases }}
{{- if and $db.connectionInfo (not $db.connectionInfo.secretName) $db.connectionInfo.password }}
{{- fail (printf "databases[%d].connectionInfo.password is set inline: use connectionInfo.secretName (or set allowInlineCredentials=true)" $i) }}
{{- end }}
{{- with $db.objectStorage }}{{- with .azure }}
{{- if and (not .secretName) (or .storageKey .sasToken) }}
{{- fail (printf "databases[%d].objectStorage.azure storageKey/sasToken is set inline: use azure.secretName (or set allowInlineCredentials=true)" $i) }}
{{- end }}
{{- end }}{{- end }}
{{- end }}
{{- with .Values.notifications.slack }}
{{- if and .enabled .webhookUrl (not .webhookUrlFromSecret) }}
{{- fail "notifications.slack.webhookUrl is set inline: use notifications.slack.webhookUrlFromSecret (or set allowInlineCredentials=true)" }}
{{- end }}
{{- end }}
{{- end }}
{{- range $i, $db := .Values.databases }}
{{- if eq $db.type "clickhouse" }}
{{- $base := "" }}
{{- range $db.extraEnv }}{{- if eq .name "CLICKHOUSE_BASE_BACKUP_PERIODICITY" }}{{- $base = .value }}{{- end }}{{- end }}
{{- if $base }}
{{- $baseRetention := -1 }}
{{- range $db.periodicity }}{{- if eq .type $base }}{{- $baseRetention = int (.retentionDays | default 0) }}{{- end }}{{- end }}
{{- if lt $baseRetention 0 }}
{{- fail (printf "databases[%d]: CLICKHOUSE_BASE_BACKUP_PERIODICITY=%s has no matching periodicity" $i $base) }}
{{- end }}
{{- range $db.periodicity }}
{{- if and (ne .type $base) (gt (int (.retentionDays | default 0)) $baseRetention) }}
{{- fail (printf "databases[%d]: %s retention (%v days) outlives its %s base (%d days); incrementals would point to deleted base backups. Keep base retention >= incremental retention + one base interval" $i .type .retentionDays $base $baseRetention) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
