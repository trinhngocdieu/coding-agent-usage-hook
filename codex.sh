#!/usr/bin/env bash
set -eu
if [[ -x $HOME/.local/share/coding-agent-usage-hook/bin/jq ]]; then
  export PATH="$PATH:$HOME/.local/share/coding-agent-usage-hook/bin"
fi
root=$(dirname "$0")
if [[ -r $root/usd-per-credit ]]; then
  export CODEX_USD_PER_CREDIT="$(<"$root/usd-per-credit")"
fi
report() {
  local hook path target snapshot=null budget=null
  hook=$(cat)
  path=$(jq -er '.transcript_path | strings' <<<"$hook") || return 1
  # MCP refreshes the visible thread once a second. A stale marker must
  # never silence a Desktop session after a CLI closes or switches threads.
  local id active
  id=$(jq -r '.session_id // empty' <<<"$hook")
  if [[ -z $id && ${path##*/} =~ ([0-9a-fA-F-]{36})\.jsonl$ ]]; then id=${BASH_REMATCH[1]}; fi
  if [[ $id =~ ^[a-zA-Z0-9_-]{1,100}$ && -f $root/footer-$id ]]; then
    active=$(cat "$root/footer-$id")
    if [[ $active =~ ^[0-9]{10}$ ]] && (( $(date +%s) - active < 10 )); then return 0; fi
  fi
  [[ -f $path && -r $path ]] || return 1
  target=$(jq -r '.turn_id // ""' <<<"$hook") || return 1
  if [[ -e $root/budget.json ]]; then
    budget=$(jq -ce 'objects' "$root/budget.json") || budget=null
  elif [[ -f $root/detected.json ]]; then
    snapshot=$(jq -ce 'objects' "$root/detected.json") || snapshot=null
  fi
  # Skip message bodies and tool output before parsing JSONL.
  LC_ALL=C grep -aE '"(task_started|turn_context|token_count)"' <"$path" |
    jq -Rnec --arg target "$target" --arg month "$(date +%Y-%m)" \
      --argjson budget "$budget" --argjson snapshot "$snapshot" -f "$root/codex.jq"
}
report 2>/dev/null || echo '{"systemMessage":"📊 Usage unavailable for this turn"}'
