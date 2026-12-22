#!/usr/bin/env bash
set -eu
root=$(dirname "$0")
report() {
  local hook path target snapshot=null budget=null
  hook=$(cat)
  path=$(jq -er '.transcript_path | strings' <<<"$hook") || return 1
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
