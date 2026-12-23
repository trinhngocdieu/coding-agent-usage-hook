# Use two private pipes for the initialize/initialized handshake on Bash 3.2.
read_limit() (
  cd "$HOME" || exit 1
  local pipes pid line remaining id
  pipes=$(mktemp -d) || exit 1
  mkfifo "$pipes/in" "$pipes/out" || exit 1
  codex app-server <"$pipes/in" >"$pipes/out" 2>/dev/null &
  pid=$!
  trap 'kill -KILL "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; rm -f "$pipes/in" "$pipes/out"; rmdir "$pipes"' EXIT
  exec 3>"$pipes/in" 4<"$pipes/out"
  SECONDS=0
  printf '%s\n' '{"id":0,"method":"initialize","params":{"clientInfo":{"name":"turn-usage","version":"1"}}}' >&3
  for id in 0 1; do
    while :; do
      remaining=$((8 - SECONDS))
      (( remaining > 0 )) && IFS= read -r -t "$remaining" line <&4 || exit 1
      jq -e --argjson id "$id" '.id == $id' <<<"$line" >/dev/null || continue
      jq -e 'has("error") | not' <<<"$line" >/dev/null || exit 1
      break
    done
    if [[ $id == 0 ]]; then
      printf '%s\n' '{"method":"initialized"}' '{"id":1,"method":"account/rateLimits/read","params":{"excludeResetCreditDetails":true}}' >&3
    fi
  done
  jq -ce '.result.rateLimits.individualLimit
    | select((.resetsAt | tonumber?) > now and (.limit | tonumber?) > 0 and (.used | tonumber?) >= 0)
    | select((.unit // "credit") == "credit" or .unit == "usd")
    | {limit, used, resetsAt, unit: (.unit // "credit")}' <<<"$line"
)

# One attempt per 15-minute window across all CLI and Desktop sessions.
# A crashed process cannot block attempts in the next window.
refresh_limit() (
  umask 077
  local slot old limit tmp
  slot=$(( $(date +%s) / 900 ))
  mkdir "$root/.refresh-$slot" || exit 0
  for old in "$root"/.refresh-[0-9]*; do
    [[ $old == "$root/.refresh-$slot" ]] || rmdir "$old" 2>/dev/null || :
  done
  limit=$(read_limit) || exit 1
  [[ -f $root/refresh-enabled ]] || exit 0
  tmp=$(mktemp "$root/detected.json.XXXXXX") || exit 1
  trap 'rm -f "$tmp"' EXIT
  printf '%s\n' "$limit" >"$tmp" && mv -f "$tmp" "$root/detected.json"
)

load_budget() {
  budget=null snapshot=null
  if [[ -f $root/budget.json ]]; then
    budget=$(jq -ce 'objects' "$root/budget.json") || budget=null
  elif [[ -f $root/detected.json ]]; then
    snapshot=$(jq -ce 'objects' "$root/detected.json") || snapshot=null
    if [[ -f $root/refresh-enabled ]] && command -v codex >/dev/null &&
       jq -e '(.resetsAt | tonumber?) <= now' <<<"$snapshot" >/dev/null &&
       [[ ! -d $root/.refresh-$(($(date +%s) / 900)) ]]; then
      refresh_limit </dev/null >/dev/null 2>&1 &
    fi
  fi
}
