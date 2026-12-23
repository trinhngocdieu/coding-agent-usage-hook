#!/usr/bin/env bash
# Use mock clients, a private HOME and a PATH without Python or real package managers.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
export HOME="$tmp/home with spaces"
unset USAGE_BAR_STYLE CODEX_USD_PER_CREDIT
real_jq=$(command -v jq)
for tool in bash sh cat mkdir mktemp mv rm rmdir ln chmod touch stat cp awk sed grep date dirname mkfifo find sleep; do
  ln -s "$(command -v "$tool")" "$tmp/bin/$tool"
done
export PATH="$tmp/bin"
export real_jq
fail() { echo "FAIL: $*" >&2; exit 1; }
contains() { [[ $1 == *"$2"* ]] || fail "Expected $2 in $1"; }
reject() { if bash install.sh "$@" >/dev/null 2>&1; then fail "Unexpected success: $*"; fi; }

# Simulate a Mac without Homebrew or jq, without making network requests.
(
  export HOME="$tmp/mac home"
  private="$HOME/.local/share/coding-agent-usage-hook/bin/jq"
  cat > "$PATH/uname" <<'MOCK'
#!/bin/sh
case "$1" in -s) echo Darwin ;; -m) echo arm64 ;; esac
MOCK
  cat > "$PATH/curl" <<'MOCK'
#!/bin/sh
while [ "$#" -gt 0 ] && [ "$1" != -o ]; do shift; done
[ "$3" = https://github.com/jqlang/jq/releases/download/jq-1.8.2/jq-macos-arm64 ] || exit 1
cp "$real_jq" "$2"
MOCK
  cat > "$PATH/shasum" <<'MOCK'
#!/bin/sh
cat >/dev/null
echo "${digest:-invalid}  -"
MOCK
  chmod +x "$PATH/uname" "$PATH/curl" "$PATH/shasum"
  reject
  [[ ! -e $private && ! -e $HOME/.claude/settings.json ]] || fail "Accepted bad checksum"
  export digest=2d75340ba57a4b4b4c8708a21c2dc8e958a48aaa8bba13b27f77f6e4c0eca07e
  reject --offline
  reject --remove
  bash install.sh
  [[ -x $private ]] || fail "Missing private jq"
  rm "$PATH/uname" "$PATH/curl" "$PATH/shasum"
  bash install.sh --offline
  bash install.sh --remove
)

cat > "$PATH/brew" <<'MOCK'
#!/bin/sh
[ "$*" = "install jq" ] || exit 1
ln -s "$real_jq" "$PATH/jq"
MOCK
cat > "$PATH/codex" <<'MOCK'
#!/bin/sh
echo call >> "$HOME/account-calls"
read -r init
echo '{"id":0,"result":{}}'
read -r ready
read -r query
echo '{"id":1,"result":{"rateLimits":{"individualLimit":{"limit":"100","used":"30","unit":"usd","resetsAt":4102444800}}}}'
MOCK
chmod +x "$PATH/brew" "$PATH/codex"
reject --offline
reject --remove
reject typo
[[ ! -e $PATH/jq ]] || fail "Unexpected package installation"
settings="$HOME/.claude/settings.json"
hooks="$HOME/.codex/hooks.json"
mkdir -p "$HOME/.claude"
echo '{"statusLine":{"command":"custom"}}' >"$settings"
reject claude
jq -e '.statusLine.command=="custom"' "$settings" >/dev/null
echo '{"hooks":{"Stop":[{"hooks":[{"command":"echo ok"}]}]},"other":true}' >"$settings"
bash install.sh
bash install.sh
jq -e '(.hooks.Stop|length)==2' "$settings" >/dev/null
jq -e '(.hooks.Stop|length)==1' "$hooks" >/dev/null
claude=$(jq -r '.hooks.Stop[-1].hooks[0].command' "$settings")
status=$(jq -r '.statusLine.command' "$settings")
codex=$(jq -r '.hooks.Stop[-1].hooks[0].command' "$hooks")
invoke() { sh -c "$1" <<<"$2" | jq -er .systemMessage; }
log="$HOME/events.jsonl"
payload=$(jq -nc --arg path "$log" '{transcript_path:$path, turn_id:"2"}')
folder="$HOME/.codex/turn-usage"
events() {
  jq -nc --arg model "$1" --argjson used "$2" --argjson limits "$3" '
    (1,2) as $i |
    {type:"event_msg",payload:{type:"task_started",turn_id:($i|tostring)}},
    {type:"turn_context",payload:{model:$model}},
    {type:"event_msg",payload:{type:"token_count",rate_limits:$limits,
      info:{total_token_usage:{total_tokens:($i*1000),input_tokens:($i*1000)},
        model_context_window:100,last_token_usage:{total_tokens:$used}}}}' > "$log"
}
events gpt-6-astra 13 '{}'
msg=$(invoke "$codex" "$payload")
contains "$msg" 'Turn 1k tok (≈$0.010) ‹ Session 2k tok (≈$0.020)'
contains "$msg" '70% $70/$100*'
echo '{"limit":12500,"used":2711.75,"unit":"credit","resetsAt":4102444800}' > "$folder/detected.json"
contains "$(invoke "$codex" "$payload")" '78% 9.8k/12.5k cr*'
echo 0.04 > "$folder/usd-per-credit"
contains "$(invoke "$codex" "$payload")" '78% ≈$392/$500*'
echo invalid > "$folder/usd-per-credit"
contains "$(invoke "$codex" "$payload")" '78% 9.8k/12.5k cr*'
rm "$folder/usd-per-credit"
echo '{"limit":100,"used":30,"resetsAt":1}' >"$folder/detected.json"
bash install.sh codex --offline
[[ ! -e $folder/refresh-enabled ]] || fail "Offline refresh enabled"
[[ $(invoke "$codex" "$payload") != *Budget* ]] || fail "Expired limit"
bash install.sh codex
: > "$HOME/account-calls"
[[ $(invoke "$codex" "$payload") != *Budget* ]] || fail "Expired limit during refresh"
for ((i=0; i<100; i++)); do
  if jq -e '.resetsAt==4102444800' "$folder/detected.json" >/dev/null; then break; fi
  sleep 0.1
done
events unknown 13 '{"individual_limit":{"limit":99,"used":10,"resets_at":1}}'
contains "$(invoke "$codex" "$payload")" '70% $70/$100*'
[[ $(cat "$HOME/account-calls") == call ]] || fail "Expected one refresh"
echo '{"month":"2000-12","limit":123,"spent":100}' > "$folder/budget.json"
contains "$(invoke "$codex" "$payload")" '100% $123/$123'
jq -e '.spent==100' "$folder/budget.json" >/dev/null || fail "Changed manual file"
echo '{"month":"2999-01","limit":123,"spent":100}' > "$folder/budget.json"
[[ $(invoke "$codex" "$payload") != *Budget* ]] || fail "Future manual limit"
rm "$folder/budget.json"
events unknown 13 '{"individual_limit":{"limit":"200","used":"50"}}'
contains "$(invoke "$codex" "$payload")" '75% 150/200 cr'
jq -n --arg month "$(date +%Y-%m)" '{month:$month,limit:100,spent:20}' > "$folder/budget.json"
events unknown 13 '{"primary":{"window_minutes":300,"used_percent":30},"individual_limit":{"limit":200,"used":50,"unit":"usd"}}'
msg=$(invoke "$codex" "$payload")
contains "$msg" 'Turn 1k tok ‹ Session 2k tok'
contains "$msg" '87% left (87 / 100)
💰 Budget 🟩🟩🟩🟩🟩🟩🟩🟩⬜⬜'
contains "$msg" '5h      🟩🟩🟩🟩🟩🟩🟩⬜⬜⬜ 70%'
contains "$msg" '75% $150/$200'
contains "$msg" '80% $80/$100'
for p in 0 1 19 20 49 50 99 100; do
  events unknown "$((100-p))" '{}'
  case $p in
    0) bar=⬜⬜⬜⬜⬜⬜⬜⬜⬜⬜ ;;
    1) bar=🟥⬜⬜⬜⬜⬜⬜⬜⬜⬜ ;;
    19) bar=🟥🟥⬜⬜⬜⬜⬜⬜⬜⬜ ;;
    20) bar=🟨🟨⬜⬜⬜⬜⬜⬜⬜⬜ ;;
    49) bar=🟨🟨🟨🟨🟨⬜⬜⬜⬜⬜ ;;
    50) bar=🟩🟩🟩🟩🟩⬜⬜⬜⬜⬜ ;;
    99) bar=🟩🟩🟩🟩🟩🟩🟩🟩🟩⬜ ;;
    100) bar=🟩🟩🟩🟩🟩🟩🟩🟩🟩🟩 ;;
  esac
  msg=$(invoke "$codex" "$payload")
  contains "$msg" "Context $bar"
  contains "$msg" "$p% left ($p / 100)"
done
contains "$(invoke "$codex" '{}')" unavailable
# Codex CLI requests a thread-specific footer, while Desktop gets Stop output.
cli_dir="$HOME/.codex/sessions/2026/01/01"
mkdir -p "$cli_dir"
cp "$log" "$cli_dir/rollout-demo-alpha.jsonl"
read_footer() {
  jq -nc --arg thread "$1" --argjson total "$2" '{
    id:2,method:"resources/read",params:{uri:"ui://turn-usage/footer",_meta:{
      "com.openai/codex-statusline-state":{app:{ui_extensions_version:1},thread:{
        id:$thread,usage:{total:{total_input_tokens:$total,output_tokens:0},
        context:{context_window_size:10000,used_tokens:1100}}}}}}}'
}
{
  echo '{"id":0,"method":"initialize"}'
  echo '{"method":"notifications/initialized"}'
  echo '{"id":1,"method":"tools/list"}'
  read_footer alpha 2000
  read_footer beta 3000
} | bash "$folder/codex-footer.sh" > "$HOME/responses"
jq -se '
  def tree: .result.contents[0].text|fromjson;
  def visible: if type=="string" then . else [.children[] | visible] | join("") end;
  length==4 and .[0].result.capabilities.resources=={} and
  .[1].result.tools[0]._meta["openai/ui"].entrypoints==[{type:"statusline",resourceUri:"ui://turn-usage/footer"}] and
  (.[2]|tree|.props.wrap=="wrap" and .props.rowGap==0) and
  (.[2]|tree|visible|contains("Turn 1k tok") and contains("89% left") and contains("80% left ($80.00 / $100)")) and
  (.[3]|tree|visible|contains("Session 3k tok") and (contains("Turn 1k")|not))
' "$HOME/responses" >/dev/null || fail "Footer discovery or thread isolation"
[[ -z $(sh -c "$codex" <<<"$(jq '.session_id="beta"' <<<"$payload")") ]] || fail "CLI Stop duplicated"
contains "$(invoke "$codex" "$payload")" "Session 2k"
echo 1000000000 > "$folder/footer-beta"
(
  mv "$folder/budget.json" "$folder/manual-backup"
  echo '{"month":"2000-12","limit":123,"spent":100}' > "$folder/budget.json"
  read_footer gamma 3000 | bash "$folder/codex-footer.sh" |
    jq -e '.result.contents[0].text | fromjson | .children[-1].children[-1]==" left ($123.00 / $123)"' >/dev/null
  rm "$folder/budget.json"
  echo '{"limit":12500,"used":773.75,"unit":"credit","resetsAt":4102444800}' > "$folder/detected.json"
  echo 0.04 > "$folder/usd-per-credit"
  read_footer gamma 3000 | bash "$folder/codex-footer.sh" |
    jq -e '.result.contents[0].text | fromjson | .children[-1].children |
      .[1]=="💰 Budget " and .[-2].children[0]=="94%" and .[-1]==" left ($469.05 / $500)*"' >/dev/null
  mv "$folder/manual-backup" "$folder/budget.json"
)

contains "$(invoke "$codex" "$(jq '.session_id="beta"' <<<"$payload")")" "Session 2k"

export COLUMNS=210 USAGE_BAR_STYLE=plain
for i in 0 1 2; do
  data=$(jq -nc --argjson i "$i" '{session_id:"demo",private:"omit",cost:{total_cost_usd:($i/10)},
    context_window:{total_input_tokens:($i*100),total_output_tokens:($i*10),used_percentage:25}}')
  msg=$(sh -c "$status" <<<"$data")
  contains "$msg" "75% left"
  if ((i>0)); then
    [[ -z $(sh -c "$claude" <<<"$data") ]] || fail "Duplicate CLI notice"
    [[ $(sh -c "$status" <<<"$data") == "$msg" ]] || fail "Turn lost on refresh"
    contains "$msg" '🪙 Turn 110 tok (≈$0.100)'
  fi
done
contains "$msg" "Session 220 tok"
cache="$HOME/.claude/turn-usage/cache"
if grep -q omit "$cache/demo.json"; then fail "Private field cached"; fi
sample() {
  data=$(jq -c "$1" <<<"$data")
  line=$(sh -c "$status" <<<"$data")
  msg=$line
  [[ -z $(sh -c "$claude" <<<"$data") ]] || fail "Duplicate CLI notice"
}
sample '.rate_limits.spend_limit={period:"monthly",used_usd:25,limit_usd:100}'
contains "$msg" '75% left ($75.00 / $100)'
sample '.context_window.used_percentage=85 | .rate_limits.spend_limit.used_usd=73'
contains "$msg" '🪟 Context ■■□□□□□□□□ 15%'
contains "$msg" '💰 Budget ■■■□□□□□□□ 27%'
[[ $msg != *$'\n'* ]] || fail "Wide terminal wrapped"
colored=$(TERM=xterm-256color NO_COLOR= USAGE_BAR_STYLE=color sh -c "$status" <<<"$data")
contains "$colored" $'\033[38;5;196m■'
contains "$colored" $'\033[31m15%'
contains "$colored" $'\033[33m27%'
contains "$msg" ' ‹ Session'
[[ $msg != *$'\033'* ]] || fail "Plain mode contains ANSI colors"
[[ $(sed $'s/\033\\[[0-9;]*m//g' <<<"$colored") == "$msg" ]] || fail "Color changed the layout"
for width in 40 60 80 100 120 155 210; do
  result=$(COLUMNS=$width sh -c "$status" <<<"$data")
  contains "$result" '15% left'
  contains "$result" '27% left'
  contains "$result" '$27.00'
  contains "$result" '110'
  contains "$result" '220'
  jq -Rse --argjson width "$width" 'split("\n") | all(.[]; gsub("[🪙🪟💰📊]";"xx") | length <= ($width-4))' <<<"$result" >/dev/null ||
    fail "Overflow at $width: $result"
done
sample '.rate_limits.spend_limit.period="weekly"'
[[ $msg != *Budget* ]] || fail "Weekly limit shown as monthly"
bash "$HOME/.claude/turn-usage/claude.sh" credits 20 100
sample '.context_window += {context_window_size:200000,used_percentage:40,current_usage:{input_tokens:4000,cache_creation_input_tokens:10000,cache_read_input_tokens:50000}}'
contains "$msg" '68% left (136k / 200k)'
contains "$msg" '$80.00'
sample '.context_window += {current_usage:null,total_input_tokens:64000}'
contains "$line" '68% left (136k / 200k)'
sample '.context_window.context_window_size=0'
contains "$line" '60% left'
sample '.context_window.remaining_percentage=27'
contains "$line" '27% left'
sample '.context_window += {context_window_size:100,total_input_tokens:101} | .rate_limits.spend_limit={period:"monthly",used_usd:110,limit_usd:99.50}'
contains "$msg" '0% left (0 / 100)'
contains "$msg" '0% left ($0.00 / $99.50)'

# Multiple status refreshes and repeated Stop calls charge a turn only once.
data=$(jq -c 'del(.rate_limits) | .cost.total_cost_usd=0.7' <<<"$data")
live=$(sh -c "$status" <<<"$data")
contains "$live" '$79.50'
for i in 1 2; do
  [[ -z $(sh -c "$claude" <<<"$data") ]] || fail "Duplicate CLI notice"
  [[ $(sh -c "$status" <<<"$data") == "$live" ]] || fail "Unstable budget"
done
unset USAGE_BAR_STYLE
desktop=$(jq -nc --arg path "$log" '{session_id:"desktop", transcript_path:$path}')
jq -nc '
  def prompt: {type:"user",message:{content:"hi"}};
  def reply($id): {type:"assistant",sessionId:"desktop",message:{
    id:$id,model:"claude-fable-5-2",usage:{input_tokens:1000,output_tokens:100,
    cache_read_input_tokens:10000,cache_creation_input_tokens:1000,
    cache_creation:{ephemeral_1h_input_tokens:500,ephemeral_5m_input_tokens:500}}}};
  prompt,reply("a"),prompt,reply("b"),reply("b"),
  {type:"user",message:{content:[{type:"tool_result"}]}},reply("c"),
  (reply("d")|.isSidechain=true),(reply("e")|.sessionId="other")' >"$log"
echo '{' >>"$log"
msg=$(invoke "$claude" "$desktop")
contains "$msg" '🪙 Turn 24.2k tok (≈$0.054) ‹ Session 36.3k tok (≈$0.081)'
contains "$msg" '🪟 Context 🟩🟩🟩🟩🟩🟩🟩🟩🟩⬜ 99% left (988k / 1M)
💰 Budget  🟩🟩🟩🟩🟩🟩🟩🟩⬜⬜'
contains "$msg" '$79.50'
[[ $msg == 🪙* && $msg == "$(invoke "$claude" "$desktop")" && ! -e $cache/desktop.turn ]] || fail "Desktop baseline"
echo '{"type":"assistant","message":{"usage":{"input_tokens":12,"output_tokens":1}}}' > "$log"
contains "$(invoke "$claude" "$desktop")" 'Turn 13 tok ‹ Session 13 tok'
echo 'bad data' >"$log"
[[ $(invoke "$claude" "$desktop") == 💰* ]] || fail "Missing budget fallback"
rm "$log"
[[ $(invoke "$claude" "$desktop") == 💰* ]] || fail "Missing transcript"
bash install.sh --remove
jq -e '. == {hooks:{Stop:[{hooks:[{command:"echo ok"}]}]},other:true}' "$settings" >/dev/null
jq -e '. == {}' "$hooks" >/dev/null

# Migration changes only the old, unmodified command.
echo '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"python3 \"$HOME/.codex/turn-usage/codex.py\"","timeout":10}]}]}}' >"$hooks"
bash install.sh codex --offline
jq -e --arg cmd "$codex" '(.hooks.Stop|length)==1 and .hooks.Stop[0].hooks[0].command==$cmd' "$hooks" >/dev/null
echo 'Passed'
