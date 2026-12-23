#!/usr/bin/env bash
# Local stdio MCP provider. No network requests or changes to the transcript.
set -u
umask 077
if [[ -x $HOME/.local/share/coding-agent-usage-hook/bin/jq ]]; then
  export PATH="$PATH:$HOME/.local/share/coding-agent-usage-hook/bin"
fi
root=$(cd "$(dirname "$0")" && pwd)
if [[ -r $root/usd-per-credit ]]; then
  export CODEX_USD_PER_CREDIT="$(<"$root/usd-per-credit")"
fi
home=${CODEX_HOME:-$HOME/.codex}
previous='' path='' stamp='' saved=null
# The snapshot contains session totals but no turn boundaries. Cache only the
# selected thread's numeric results, and parse again when the rollout changes.
load_turn() {
  local thread=$1 current
  if [[ $previous != "$thread" ]]; then
    previous=$thread path='' stamp='' saved=null
  fi
  [[ $thread =~ ^[a-zA-Z0-9_-]{1,100}$ ]] || return
  if [[ ! -f $path ]]; then
    saved=null stamp=""
    local files=("$home"/sessions/*/*/*/rollout-*-"$thread".jsonl)
    path=${files[0]}
  fi
  [[ -f $path && ! -L $path ]] || return
  current=$(stat -c "%Y:%s" "$path" 2>/dev/null || stat -f '%m:%z' "$path") || return
  [[ $stamp != "$current" ]] || return
  saved=$(LC_ALL=C grep -aE '"(task_started|turn_context|token_count)"' <"$path" |
    jq -Rnc --arg target '' --arg mode cache --arg month '' --argjson budget null \
      --argjson snapshot null -f "$root/codex.jq") || saved=null
  stamp=$current
}

while IFS= read -r request; do
  summary=null
  thread=$(jq -er 'select(.method=="resources/read" and .params.uri=="ui://turn-usage/footer")
    | .params._meta["com.openai/codex-statusline-state"].thread.id | strings' <<<"$request" 2>/dev/null) || thread=''
  if [[ $thread =~ ^[a-zA-Z0-9_-]{1,100}$ ]]; then
    load_turn "$thread"
    budget=null snapshot=null
    if [[ -f $root/budget.json ]]; then
      budget=$(jq -ce 'objects' "$root/budget.json") || budget=null
    elif [[ -f $root/detected.json ]]; then
      snapshot=$(jq -ce 'objects' "$root/detected.json") || snapshot=null
    fi
    summary=$(jq -c --arg target '' --arg mode footer --arg month "$(date +%Y-%m)" \
      --argjson budget "$budget" --argjson snapshot "$snapshot" --argjson saved "$saved" \
      -f "$root/codex.jq" <<<"$request") || summary=null
  fi
  response=$(jq -c --argjson summary "$summary" -f "$root/footer.jq" <<<"$request") || continue
  [[ -n $response ]] || continue
  printf '%s\n' "$response"
  # Stop hooks are shared with Desktop. Suppress only this live footer's thread.
  if [[ $summary != null && -n $thread ]]; then
    if [[ ! -L $root/footer-$thread ]]; then date +%s > "$root/footer-$thread"; fi
  fi
done
