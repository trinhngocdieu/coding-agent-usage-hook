#!/bin/bash
# Shows Claude usage after each turn, compactly, with emoji bars.
#
#   claude.sh statusline   Render the live CLI summary and cache usage.
#   claude.sh stop         Finalize CLI accounting silently, or notify Desktop.
#   claude.sh credits      Set or show the monthly estimate.
#
# Reads the hook/status-line JSON on stdin. Needs jq.

umask 077
if [[ -x $HOME/.local/share/coding-agent-usage-hook/bin/jq ]]; then
  export PATH="$PATH:$HOME/.local/share/coding-agent-usage-hook/bin"
fi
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
    if [ "$p" -ge 50 ]; then on="🟩"; elif [ "$p" -ge 20 ]; then on="🟨"; else on="🟥"; fi
    off="⬜"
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
  if [ -z "$source" ]; then
    source="$(credits_now)" || return
    # Include the live turn before Stop records it in the local ledger.
    if known "$pending"; then
      source="$(awk -v delta="$pending" '{printf "%.9f\t%s", $1+delta, $2}' <<<"$source")"
    fi
  fi
  IFS=$'\t' read -r spent limit <<<"$source"
  [ -n "$limit" ] || return
  IFS=$'\t' read -r left pct cap <<<"$(awk -v s="$spent" -v l="$limit" 'BEGIN {
    left = l - s; if (left < 0) left = 0
    if (l <= 0 || s < 0) exit 1
    cap = sprintf("%.2f", l)
    sub(/[.]00$/, "", cap)
    printf "%.2f\t%d\t%s\n", left, int(100 * left / l + 0.5), cap }')"
  [ -n "$cap" ] || return
  if [ "$mode" = statusline ]; then
    printf '%s %s %s' "$pct" "$left" "$cap"
    return
  fi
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

# Measure before adding ANSI styles. Claude reserves four columns for its UI.
render_status() {
  local width=${COLUMNS:-80} style=${USAGE_BAR_STYLE:-color}
  [[ $width =~ ^[1-9][0-9]{0,4}$ ]] || width=80
  [[ -z ${NO_COLOR:-} && ${TERM:-} != dumb ]] || style=plain
  local suffix="" reset=""
  if known "$ctx_tokens_left" && known "$capacity"; then
    suffix="$(tok "$ctx_tokens_left") / $(tok "$capacity")"
  fi
  known "$five_reset" && reset="$(reset_at "$five_reset" '%H:%M')"
  # All separators and bar cells are single-column, including in plain mode.
  LC_ALL=C awk -v width="$width" -v style="$style" -v ctx="$ctx" -v detail="$suffix" \
    -v five="$five" -v reset="$reset" -v budget="$1" '
    function add(name, text, percent) {
      label[++n]=name; value[n]=text; pct[n]=percent
      icon[n]=(name=="Session" && n==1 ? "🪙" : icons[name])
      hue[n]=(percent>=50 ? 32 : percent>=20 ? 33 : 31)
    }
    function meter_cell(index0, size, filled,   shade) {
      if (index0>=filled) return paint("2","□")
      shade=palette[1+int(10*index0/size)]
      return paint(gradient ? "38;5;" shade : (index0/size<0.2 ? 31 : index0/size<0.5 ? 33 : 32),"■")
    }
    function cells(text) {
      gsub(/≈|→/, "x", text)
      return length(text)
    }
    function format_segments(size, compact,   i, name, text, count, j, bar) {
      total=0
      for (i=1; i<=n; i++) {
        name=label[i]; text=value[i]; bar=""
        if (compact) {
          if (name=="Context") name="Ctx"
          if (name=="Session") name="Sess"
          sub(/ tok/, "", text); gsub(/[()]/, "", text); gsub(/ \/ /, "/", text)
        }
        if (pct[i] != "-") {
          count=int((pct[i]*size+50)/100)
          if (pct[i]>0 && count==0) count=1
          if (pct[i]<100 && count==size) count--
          for (j=0; j<size; j++) bar=bar meter_cell(j,size,count)
          if (text!="" && name!="5h") text=compact ? " " text : " (" text ")"
          text=pct[i] "% left" text
        }
        chip[i]=(icon[i]!="" ? icon[i] " " : "") name
        body[i]=text; meter[i]=bar
        span[i]=length(name)+(icon[i]!="" ? 3 : 0)+1+cells(text)+(size && bar!="" ? size+1 : 0)
        total+=span[i]+(i>1 ? 3 : 0)
      }
    }
    function paint(code, text) {
      return style=="plain" ? text : esc code "m" text esc "0m"
    }
    function draw(   i, used, item) {
      for (i=1; i<=n; i++) {
        if (used && (i==break_at || used+3+span[i]>width)) {printf "\n"; used=0}
        if (used) {printf "%s", paint("2"," ‹ "); used+=3}
        item=chip[i] " "
        if (meter[i]!="") item=item meter[i] " "
        if (pct[i]!="-") sub(/^[0-9]+%/, paint(hue[i],pct[i] "%"),body[i])
        printf "%s%s", item, body[i]
        used+=span[i]
      }
      if (n) printf "\n"
    }
    BEGIN {
      width-=4; esc=sprintf("%c[",27)
      icons["Turn"]="🪙"; icons["Context"]="🪟"; icons["Budget"]="💰"; icons["5h"]="📊"
      gradient=(ENVIRON["TERM"] ~ /256color/ || ENVIRON["COLORTERM"] ~ /truecolor|24bit/)
      split("196 202 208 214 220 226 190 154 118 82",palette," ")
    }
    NF {name=$1; sub(/^[^ ]+ /,""); add(name,$0,"-")}
    END {
      tokens=n
      if (ctx!="-") add("Context",detail,ctx)
      if (five!="-") add("5h",reset,five)
      if (split(budget,b," ")==3) add("Budget","$" b[2] " / $" b[3],b[1])
      format_segments(10,0)
      if (total>width) format_segments(5,0)
      if (total>width) format_segments(4,1)
      if (total>width) format_segments(0,1)
      # Once wrapping is necessary, group the two token counts together
      # and restore meters if all remaining fields fit on the next row.
      if (total>width && tokens && tokens<n) {
        break_at=tokens+1
        format_segments(5,1)
        remaining=0
        for (i=break_at; i<=n; i++) remaining+=span[i]+(i>break_at ? 3 : 0)
        if (remaining>width) format_segments(0,1)
      }
      draw()
    }' <<<"$(printf '%s\n' "${parts[@]}")"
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
  if [ ! -s "$baseline" ]; then
    stats <<<"$input" >"$baseline"
  fi
else
  find "$cache_dir" -type f -mtime +7 -delete 2>/dev/null
  # Let the debounced status line deliver the last sample.
  sleep 0.4
fi

pending="-"
ctx="-"; five="-"; five_reset="-"
cost="-"; tin="-"; tout="-"
if [ -s "$cache" ]; then
  IFS=$'\t' read -r ctx ctx_tokens_left capacity five five_reset <<<"$(extract <"$cache")"
  IFS=$'\t' read -r cost tin tout <<<"$(stats <"$cache")"
fi

# Keep transcript estimates separate from the CLI baseline and spending ledger.
fallback=""
if [ "$mode" = stop ] && [ ! -s "$cache" ]; then
  transcript="$(jq -r '.transcript_path // empty' <<<"$input" 2>/dev/null)"
  if [[ $transcript == *.jsonl && -f $transcript && -r $transcript ]]; then
    fallback="$(jq -Rnr --arg sid "$sid" -f "$(dirname "$0")/claude_transcript.jq" <"$transcript" 2>/dev/null)"
  fi
  if [ -n "$fallback" ]; then
    IFS=$'\t' read -r turn_cost turn_in turn_out cost tin tout ctx ctx_tokens_left capacity <<<"$fallback"
  fi
fi

context=""
if [ "$mode" = stop ] && known "$ctx"; then
  context="🪟 Context $(blocks "$ctx") $(context_suffix)"
fi
parts=()
if [ -n "$fallback" ]; then
  parts+=("$(spend 'Turn' "$turn_cost" "$turn_in" "$turn_out")")
  parts+=("$(spend 'Session' "$cost" "$tin" "$tout")")
elif known "$cost" || known "$tin"; then
  # Keep the last completed delta with its endpoint. Refreshes without a
  # new model response must neither clear Turn nor charge the ledger again.
  IFS=$'\t' read -r pcost ptin ptout turn_cost turn_in turn_out <"$baseline"
  if [[ $cost != "$pcost" || $tin != "$ptin" || $tout != "$ptout" ]]; then
    turn_cost="$(minus "$cost" "$pcost")"
    turn_in="$(minus "$tin" "$ptin")"
    turn_out="$(minus "$tout" "$ptout")"
    if [ "$mode" = stop ]; then
      if [ -s "$credits_conf" ] && known "$turn_cost" && awk -v c="$turn_cost" 'BEGIN { exit !(c > 0) }'; then
        printf '%s\t%s\n' "$(date +%s)" "$turn_cost" >>"$ledger"
      fi
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$cost" "$tin" "$tout" "$turn_cost" "$turn_in" "$turn_out" >"$baseline.tmp" &&
        mv "$baseline.tmp" "$baseline"
    else
      pending="$turn_cost"
    fi
  fi
  if [ -n "$turn_cost" ]; then
    parts+=("$(spend 'Turn' "$turn_cost" "$turn_in" "$turn_out")")
  fi
  parts+=("$(spend 'Session' "$cost" "$tin" "$tout")")
fi
if [ "$mode" = stop ] && [ -s "$cache" ]; then exit 0; fi
if [ "$mode" = statusline ]; then
  render_status "$(credits_line)"
  exit 0
fi
lines=()
[ "${#parts[@]}" -gt 0 ] && lines+=("🪙 $(join ' ‹ ' "${parts[@]}")")
[ -n "$context" ] && lines+=("$context")
cr="$(credits_line)"
[ -n "$cr" ] && lines+=("$cr")
known "$five" && lines+=("📊 5h      $(blocks "$five") left$(reset_at "$five_reset" '%H:%M')")
[ "${#lines[@]}" -gt 0 ] || exit 0
msg="$(join $'\n' "${lines[@]}")"

jq -cn --arg m "$msg" '{systemMessage: $m}'
