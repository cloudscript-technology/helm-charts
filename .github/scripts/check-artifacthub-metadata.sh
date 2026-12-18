#!/usr/bin/env bash
# Valida o metadado que o Artifact Hub lê de cada chart informado.
#   - ah lint: anotações artifacthub.io/* (changes, images, links...) com YAML válido.
#   - icon: a URL precisa responder 200 (ah lint não testa a URL).
#   - artifacthub.io/valuesSchema: precisa apontar para o caminho que o release
#     publica (o arquivo só existe depois do release, então não dá para testar a URL).
# Uso: check-artifacthub-metadata.sh <chart-dir>...
set -euo pipefail

base_url="https://charts.cloudscript.com.br/helm-charts"
fail=0

for chart_dir in "$@"; do
  chart_dir="${chart_dir%/}"
  chart_yaml="${chart_dir}/Chart.yaml"
  [ -f "$chart_yaml" ] || { echo "::error::${chart_yaml} não existe"; fail=1; continue; }

  name=$(yq -r '.name' "$chart_yaml")
  version=$(yq -r '.version' "$chart_yaml")
  echo "== ${name} ${version}"

  if ! ah lint --kind helm --path "$chart_dir"; then
    echo "::error file=${chart_yaml}::ah lint falhou (anotação artifacthub.io/* inválida?)"
    fail=1
  fi

  icon=$(yq -r '.icon // ""' "$chart_yaml")
  if [ -z "$icon" ]; then
    echo "::error file=${chart_yaml}::icon não definido"
    fail=1
  elif ! code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 20 -L "$icon") || [ "$code" != "200" ]; then
    echo "::error file=${chart_yaml}::icon ${icon} respondeu ${code:-erro} (esperado 200)"
    fail=1
  else
    echo "icon OK: ${icon}"
  fi

  schema=$(yq -r '.annotations["artifacthub.io/valuesSchema"] // ""' "$chart_yaml")
  expected="${base_url}/${name}/${version}/values.schema.json"
  if [ -n "$schema" ] && [ "$schema" != "$expected" ]; then
    echo "::error file=${chart_yaml}::artifacthub.io/valuesSchema = ${schema}; esperado ${expected}"
    fail=1
  fi
  if [ -n "$schema" ] && [ ! -f "${chart_dir}/values.schema.json" ]; then
    echo "::error file=${chart_yaml}::artifacthub.io/valuesSchema definido, mas ${chart_dir}/values.schema.json não existe"
    fail=1
  fi
done

exit "$fail"
