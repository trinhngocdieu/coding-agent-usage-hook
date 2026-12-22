#!/bin/bash
# Shows Claude usage after each turn, compactly, with emoji bars.
#
#   claude.sh statusline   Called by the status line. Claude Code only hands the
#                         usage numbers (cost, tokens, context window, 5-hour
#                         plan limits) to the status line, so this
#                         mode saves them per session and prints a one-line
#                         summary.
#   claude.sh credits ...  Set or show the monthly usage-credits estimate (see below).
#   claude.sh stop         Called by the Stop hook after each turn. Reads the
#                         saved numbers or falls back to transcript usage:
#                         turn and session, then context and budget bars.
#
# Reads the hook/status-line JSON on stdin. Needs jq.

umask 077
export LC_NUMERIC=C
mode="${1:-stop}"
cache_dir="$HOME/.claude/turn-usage/cache"
mkdir -p "$cache_dir"

# ---- usage credits (monthly) ----
# Prefer monthly gateway spend when available. Manual fallback starts from the
# figure you last saw in /usage, then add the cost of every turn since.
#   claude.sh credits <spent> [limit]    e.g.  claude.sh credits 167.55 500
# Re-run it whenever the estimate drifts from what /usage shows.
credits_conf="$HOME/.claude/turn-usage/usage-credits.json"   # {"limit":500,"spent":167.55,"at":<epoch>}
ledger="$HOME/.claude/turn-usage/usage-ledger.tsv"           # <epoch> TAB <turn cost in USD>

month_start() { date -d "$(date +%Y-%m)-01 00:00:00" +%s 2>/dev/null || date -j -f '%Y-%m-%d %H:%M:%S' "$(date +%Y-%m)-01 00:00:00" +%s; }

# Prints: spent  limit   (spent = last figure from /usage + turns since, this month only)
credits_now() {
  [ -s "$credits_conf" ] || return 1
  local limit spent at ms
  IFS=$'\t' read -r limit spent at <<<"$(jq -r '[.limit, .spent, .at] | @tsv' "$credits_conf" 2>/dev/null)"
  [ -n "$limit" ] || return 1
  ms="$(month_start)"
  if [ "$at" -lt "$ms" ]; then spent=0; at="$ms"; fi   # new month: credits reset
  awk -F'\t' -v at="$at" -v s="$spent" -v l="$limit" \
    '$1 > at { s += $2 } END { printf "%.2f\t%.2f\n", s, l }' "$ledger" 2>/dev/null ||
    printf '%.2f\t%.2f\n' "$spent" "$limit"
}

# credits_part -> "💰 Monthly left ≈$469.05 (94%)"
credits_part() {
  local spent limit
  IFS=$'\t' read -r spent limit <<<"$(credits_now)" || return
  [ -n "$limit" ] || return
  awk -v s="$spent" -v l="$limit" 'BEGIN {
    left = l - s; if (left < 0) left = 0
    pct = (l > 0) ? left * 100 / l : 0
    printf "💰 Monthly left ≈$%.2f (%d%%)", left, pct }'
}

# Ten cells, matching the Codex remaining-percentage display.
bar_style="${USAGE_BAR_STYLE:-emoji}"
blocks() {
  local p=$1 filled i on="■" off="□" full="" empty="" tint="" dim="" reset=""
  filled=$(( (p + 5) / 10 ))
  [ "$p" -gt 0 ] && [ "$filled" -eq 0 ] && filled=1
  [ "$p" -lt 100 ] && [ "$filled" -ge 10 ] && filled=9

  if [ "$bar_style" = "emoji" ]; then
    off="⬜"
    if [ "$p" -ge 50 ]; then on="🟩"; elif [ "$p" -ge 20 ]; then on="🟨"; else on="🟥"; fi
  elif [ "$bar_style" = "color" ]; then
    if [ "$p" -ge 50 ]; then tint=$'\033[32m'; elif [ "$p" -ge 20 ]; then tint=$'\033[33m'; else tint=$'\033[31m'; fi
    dim=$'\033[2m'; reset=$'\033[0m'
  fi

  for i in {1..10}; do
    if [ "$i" -le "$filled" ]; then full+="$on"; else empty+="$off"; fi
  done
  # Filled blocks and the percent take the colour; the empty blocks are dimmed.
  printf '%s%s%s%s%s%s%s %d%%%s' "$tint" "$full" "$reset" "$dim" "$empty" "$reset" "$tint" "$p" "$reset"
}

credits_line() {
  local spent limit left pct cap
  local source
  source="$(jq -r '
    .rate_limits.spend_limit
    | select(.period == "monthly" and (.resets_at == null or ((.resets_at | type) == "number" and .resets_at > now)))
    | select((.used_usd | type) == "number" and .used_usd >= 0)
    | select((.limit_usd | type) == "number" and .limit_usd > 0)
    | [.used_usd, .limit_usd] | @tsv' "$cache" 2>/dev/null)"
  [ -n "$source" ] || source="$(credits_now)" || return
  IFS=$'\t' read -r spent limit <<<"$source"
  [ -n "$limit" ] || return
  IFS=$'\t' read -r left pct cap <<<"$(awk -v s="$spent" -v l="$limit" 'BEGIN {
    left = l - s; if (left < 0) left = 0
    if (l <= 0 || s < 0) exit 1
    cap = sprintf("%.2f", l)
    sub(/[.]00$/, "", cap)
    printf "%.2f\t%d\t%s\n", left, int(100 * left / l + 0.5), cap }')"
  [ -n "$cap" ] || return
  printf '💰 %-7s %s left ($%s / $%s)' Budget "$(blocks "$pct")" "$left" "$cap"
}

if [ "$mode" = "credits" ]; then
  if [ -n "$2" ]; then
    old_limit="$(jq -r '.limit // empty' "$credits_conf" 2>/dev/null)"
    jq -n --argjson spent "$2" --argjson limit "${3:-${old_limit:-0}}" --argjson at "$(date +%s)" \
      '{limit: $limit, spent: $spent, at: $at}' >"$credits_conf.tmp" && mv "$credits_conf.tmp" "$credits_conf"
  fi
  credits_part && echo
  exit 0
fi

input="$(cat)"
sid="$(jq -r '.session_id // empty' <<<"$input" 2>/dev/null)"
sid="${sid//[^A-Za-z0-9_-]/}"
[ -n "$sid" ] || sid="unknown"
cache="$cache_dir/$sid.json"
baseline="$cache_dir/$sid.turn" # session totals at the end of the previous turn

# Prints: ctx_percent_left  ctx_tokens_left  capacity  five_left  five_reset  ("-" = unknown)
extract() {
  jq -r '
    def left(u): if u == null then null else ([0, 100 - u] | max) end;
    .context_window as $c |
    $c.context_window_size as $size |
    ($c.current_usage | if (.input_tokens | type) == "number" then
       .input_tokens + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0)
     else $c.total_input_tokens end) as $used |
    # Use the full window for both figures, even if auto-compact triggers earlier.
    (if ($size | type) == "number" and $size > 0 and ($used | type) == "number" and $used >= 0
     then ([0, $size - $used] | max) else null end) as $free |
    [
      ((if $free != null then 100 * $free / $size
        else $c.remaining_percentage // left($c.used_percentage) end)
       | if type == "number" then ([0, ., 100] | sort | .[1] | round) else null end),
      $free,
      $size,
      left(.rate_limits.five_hour.used_percentage),
      .rate_limits.five_hour.resets_at
    ]
    | map(if type == "number" then floor else "-" end)
    | @tsv' 2>/dev/null
}

# Prints: session cost (USD)  input tokens  output tokens   ("-" = unknown)
stats() {
  jq -r '
    [ .cost.total_cost_usd, .context_window.total_input_tokens, .context_window.total_output_tokens ]
    | map(if type == "number" then . else "-" end) | @tsv' 2>/dev/null
}

known() { [ -n "$1" ] && [ "$1" != "-" ]; }

tok() { # 1234567 -> 1.2M, 45210 -> 45.2k
  awk -v n="$1" 'BEGIN { if (n >= 1000000) printf "%.1fM", n / 1000000;
                         else if (n >= 1000) printf "%.1fk", n / 1000;
                         else printf "%d", n }' | sed 's/\.0\([kM]\)$/\1/'
}

context_suffix() {
  if known "$ctx_tokens_left" && known "$capacity"; then
    printf 'left (%s / %s)' "$(tok "$ctx_tokens_left")" "$(tok "$capacity")"
  else
    printf 'left'
  fi
}

# spend <label> <cost> <tokens in> <tokens out>  ->  "Turn 100.5k tok (≈$0.071)"
spend() {
  local out="$1"
  known "$3" && known "$4" && out+=" $(tok "$(( ${3%.*} + ${4%.*} ))") tok"
  known "$2" && out+=" (≈$(awk -v c="$2" 'BEGIN { printf "$%.3f", c }'))"
  printf '%s' "$out"
}

# minus <a> <b> -> a - b, never below 0; "-" if either side is unknown
minus() {
  if ! known "$1" || ! known "$2"; then printf -- '-'; return; fi
  awk -v a="$1" -v b="$2" 'BEGIN { d = a - b; if (d < 0) d = 0; printf "%.10f", d }'
}

reset_at() { # <epoch seconds> <date format>  ->  "   → 17:11"
  known "$1" || return
  local t
  t="$(date -d "@$1" "+$2" 2>/dev/null || date -r "$1" "+$2" 2>/dev/null)" && printf ' → %s' "$t"
}

join() { # join <separator> <items...>
  local sep="$1" out="$2"
  shift 2
  for p in "$@"; do out+="$sep$p"; done
  printf '%s' "$out"
}

if [ "$mode" = "statusline" ]; then
  jq -c '{
    cost: {total_cost_usd: .cost.total_cost_usd},
    context_window: (.context_window | {
      remaining_percentage, used_percentage, total_input_tokens, total_output_tokens,
      context_window_size,
      current_usage: (.current_usage | {input_tokens, cache_creation_input_tokens, cache_read_input_tokens})
    }),
    rate_limits: ((.rate_limits | {five_hour} | map_values({used_percentage, resets_at}))
      + {spend_limit: (.rate_limits.spend_limit | {period, used_usd, limit_usd, resets_at})})
  }' <<<"$input" >"$cache.tmp" && mv "$cache.tmp" "$cache" || exit 0
  # First sighting of this session: remember where the first measured turn starts.
  [ -f "$baseline" ] || stats <<<"$input" >"$baseline"
  IFS=$'\t' read -r ctx ctx_tokens_left capacity five _ <<<"$(extract <<<"$input")"
  parts=()
  known "$ctx" && parts+=("🪟 Context ${ctx}% $(context_suffix)")
  known "$five" && parts+=("⏱️ ${five}% left")
  [ "${#parts[@]}" -gt 0 ] && printf '%s\n' "$(join '  ·  ' "${parts[@]}")"
  exit 0
fi

# ---- stop mode ----
find "$cache_dir" -type f -mtime +7 -delete 2>/dev/null

# Give the status line a moment to save the numbers from the final reply.
sleep 0.4

ctx="-"; five="-"; five_reset="-"
cost="-"; tin="-"; tout="-"
if [ -s "$cache" ]; then
  IFS=$'\t' read -r ctx ctx_tokens_left capacity five five_reset <<<"$(extract <"$cache")"
  IFS=$'\t' read -r cost tin tout <<<"$(stats <"$cache")"
fi

# Keep transcript estimates separate from the CLI baseline and spending ledger.
fallback=""
if ! known "$tin" && ! known "$cost" && ! known "$ctx"; then
  transcript="$(jq -r '.transcript_path // empty' <<<"$input" 2>/dev/null)"
  if [[ $transcript == *.jsonl && -f $transcript && -r $transcript ]]; then
    fallback="$(jq -Rnr --arg sid "$sid" -f "$(dirname "$0")/claude_transcript.jq" <"$transcript" 2>/dev/null)"
  fi
  if [ -n "$fallback" ]; then
    IFS=$'\t' read -r turn_cost turn_in turn_out cost tin tout ctx ctx_tokens_left capacity <<<"$fallback"
  fi
fi

context=""
if known "$ctx"; then
  context="🪟 Context $(blocks "$ctx") $(context_suffix)"
fi
parts=()
if [ -n "$fallback" ]; then
  parts+=("$(spend 'Turn' "$turn_cost" "$turn_in" "$turn_out")")
  parts+=("$(spend 'Session' "$cost" "$tin" "$tout")")
elif known "$cost" || known "$tin"; then
  if [ -s "$baseline" ]; then
    IFS=$'\t' read -r pcost ptin ptout <"$baseline"
    turn_cost="$(minus "$cost" "$pcost")"
    parts+=("$(spend 'Turn' "$turn_cost" "$(minus "$tin" "$ptin")" "$(minus "$tout" "$ptout")")")
    [ -s "$credits_conf" ] && known "$turn_cost" && awk -v c="$turn_cost" 'BEGIN { exit !(c > 0) }' &&
      printf '%s\t%s\n' "$(date +%s)" "$turn_cost" >>"$ledger"
  fi
  parts+=("$(spend 'Session' "$cost" "$tin" "$tout")")
  printf '%s\t%s\t%s\n' "$cost" "$tin" "$tout" >"$baseline"
fi
lines=()
[ "${#parts[@]}" -gt 0 ] && lines+=("🪙 $(join '  ·  ' "${parts[@]}")")
[ -n "$context" ] && lines+=("$context")
known "$five" && lines+=("📊 $(printf '%-7s' 5h) $(blocks "$five") left$(reset_at "$five_reset" '%H:%M')")
cr="$(credits_line)"
[ -n "$cr" ] && lines+=("$cr")
[ "${#lines[@]}" -gt 0 ] || exit 0
msg="$(join $'\n' "${lines[@]}")"

# Desktop prefixes a blank first line with an extra "Stop says:".
if [ -z "$fallback" ] && [ -s "$cache" ]; then
  msg=$'\n'"$msg"
fi
jq -cn --arg m "$msg" '{systemMessage: $m}'
