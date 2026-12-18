#!/usr/bin/env bash
# Gera as seções "What's Changed" e "Contributors" das release notes de um chart.
# Lista os PRs que alteraram <chart>/ desde a tag anterior do mesmo chart e
# agradece os autores pelo @ do GitHub (bots ficam de fora).
#
# Uso: release-changes.sh <chart> <version>
# Requer: git com histórico e tags (fetch-depth: 0), gh autenticado (GH_TOKEN).
set -euo pipefail

chart="$1"
version="$2"
repo="${GITHUB_REPOSITORY:-cloudscript-technology/helm-charts}"
current_tag="${chart}-${version}"

# Tag anterior do mesmo chart: a maior versão abaixo da atual. O "[0-9]" evita
# casar outro chart com prefixo igual (ex.: "deploy" e "deploy-apps").
prev_tag=$( { git tag --list "${chart}-[0-9]*"; echo "$current_tag"; } | sort -uV \
  | grep -xF -B1 "$current_tag" | grep -vxF "$current_tag" || true)
if [ -n "$prev_tag" ]; then
  range="${prev_tag}..HEAD"
else
  range="HEAD"
fi

seen_prs=" "
changes=()
contributors=()

add_user() {
  local login="$1" c
  [ -z "$login" ] && return 0
  [[ "$login" == *"[bot]" ]] && return 0
  for c in ${contributors[@]+"${contributors[@]}"}; do
    [ "$c" = "@${login}" ] && return 0
  done
  contributors+=("@${login}")
}

while read -r sha; do
  [ -z "$sha" ] && continue
  pr=$(gh api "repos/${repo}/commits/${sha}/pulls" \
    --jq '[.[] | select(.merged_at != null)][0] // empty | "\(.number)\t\(.user.login)\t\(.title)"' 2>/dev/null || true)
  if [ -n "$pr" ]; then
    IFS=$'\t' read -r number login title <<< "$pr"
    if [[ "$seen_prs" != *" ${number} "* ]]; then
      seen_prs+="${number} "
      changes+=("- ${title} by @${login} in https://github.com/${repo}/pull/${number}")
      add_user "$login"
    fi
  else
    # Commit direto, sem PR: usa o login do autor do commit, se o GitHub souber.
    login=$(gh api "repos/${repo}/commits/${sha}" --jq '.author.login // empty' 2>/dev/null || true)
    subject=$(git log -1 --format=%s "$sha")
    if [ -n "$login" ]; then
      changes+=("- ${subject} by @${login} (${sha:0:7})")
    else
      changes+=("- ${subject} (${sha:0:7})")
    fi
    add_user "$login"
  fi
done < <(git log --reverse --no-merges --format=%H "$range" -- "${chart}/")

echo "## What's Changed"
echo ""
if [ ${#changes[@]} -eq 0 ] && [ -n "$prev_tag" ]; then
  echo "- No changes in \`${chart}/\` since ${prev_tag}"
elif [ ${#changes[@]} -eq 0 ]; then
  echo "- Initial release"
else
  printf '%s\n' "${changes[@]}"
fi

if [ ${#contributors[@]} -gt 0 ]; then
  echo ""
  echo "## Contributors"
  echo ""
  n=${#contributors[@]}
  list="${contributors[0]}"
  for ((i = 1; i < n; i++)); do
    if ((i == n - 1)); then list+=" and ${contributors[$i]}"; else list+=", ${contributors[$i]}"; fi
  done
  echo "Thanks ${list} for contributing to this release! 🙏"
fi

echo ""
if [ -n "$prev_tag" ]; then
  echo "**Full Changelog**: https://github.com/${repo}/compare/${prev_tag}...${current_tag}"
else
  echo "**Full Changelog**: https://github.com/${repo}/commits/${current_tag}"
fi
