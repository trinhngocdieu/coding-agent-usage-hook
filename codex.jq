# USD per million tokens: ordinary input, cache read, 30m write, output.
def rates: {
  "gpt-6.2-astra":[8,0.40,10,40], "gpt-6.2-sol":[2,0.10,2.50,10],
  "gpt-6-astra":[10,1,12.50,50], "gpt-6.1-sol":[2,0.10,2.50,10],
  "gpt-6.1-terra":[1,0.05,1.25,5], "gpt-6-luna":[0.10,0.01,0.125,0.50]
};
def price($model; $d):
  (rates[$model // ""]) as $r |
  ($d[0]-$d[1]-$d[2]) as $ordinary |
  if $r and $ordinary >= 0 and ($d|min) >= 0 then
    ($ordinary*$r[0]+$d[1]*$r[1]+$d[2]*$r[2]+$d[3]*$r[3])/1000000
  else null end;
def charge($cost): if . == null or $cost == null then null else . + $cost end;
def selected: .active != null and ($target == "" or .active == $target);
def record($p):
  if ($p.rate_limits | type) == "object" and $p.rate_limits != {} then .limits=$p.rate_limits else . end |
  if ($p.info | type) == "object" and $p.info != {} then .info=$p.info else . end |
  .info.total_token_usage as $c |
  if ($c.total_tokens|type) == "number" then
    ($c | [.input_tokens, .cached_input_tokens, .cache_write_input_tokens, .output_tokens] | map(. // 0)) as $new |
    ($c.total_tokens - .session.tokens) as $n |
    if $n != 0 or $new != .totals then
      .totals as $old |
      price(.model; [range(4) as $i | $new[$i] - $old[$i]]) as $cost |
      .session.cost |= charge($cost) |
      if selected then .turn.tokens += $n | .turn.cost |= charge($cost) else . end |
      .totals=$new
    else . end |
    .session.tokens=$c.total_tokens | .session.seen=true |
    if selected then .turn.seen=true else . end
  else . end;
def empty_row: {tokens:0,cost:0,seen:false};
def usage:
  reduce (inputs | fromjson? | objects) as $event
    ({session:empty_row, turn:empty_row, totals:[0,0,0,0]};
     $event.payload as $p |
     if $event.type == "turn_context" then .model=$p.model
     elif $event.type != "event_msg" then .
     elif $p.type == "task_started" then
       .active=$p.turn_id | .model=null |
       if $target == "" or selected then .turn=empty_row else . end
     elif $p.type == "token_count" then record($p)
     else . end);

def fixed($places):
  (if $places == 2 then 100 else 1000 end) as $factor |
  (. * $factor | round) as $n |
  (($n / $factor | floor | tostring) + "." + (("000" + ($n % $factor | tostring))[-$places:]));
def tok:
  if . >= 1000 then
    (if . >= 1000000 then [100000,"M"] else [100,"k"] end) as $unit |
    ((. / $unit[0] | round) / 10 | tostring) + $unit[1]
  else tostring end;
def row($name):
  $name + (if (.seen|not) or .tokens < 0 then " —"
  else " " + (.tokens|tok) + " tok" + (if .cost == null then "" else " (≈$" + (.cost|fixed(3)) + ")" end) end);
def bar:
  ([0,.,100] | sort | .[1] | round) as $p |
  (if $p == 0 then 0 elif $p == 100 then 10 else [1,($p/10|round),9] | sort | .[1] end) as $n |
  (if $p >= 50 then "🟩" elif $p >= 20 then "🟨" else "🟥" end) as $color |
  ([range(10) | if . < $n then $color else "⬜" end] | join("")) + " \($p)%";
def spend($label; $suffix):
  objects | (.limit | tonumber?) as $cap | (.used | tonumber?) as $used |
  (.resets_at // .resetsAt) as $reset | (.unit // "credit") as $unit |
  select($cap > 0 and $used >= 0 and ($cap|isfinite) and ($used|isfinite)
    and ($reset == null or ($reset|tonumber?) > now) and ($unit=="credit" or $unit=="usd")) |
  ([0,$cap-$used]|max) as $left |
  (if $unit=="usd" then 1 else
    (try ($ENV.CODEX_USD_PER_CREDIT|tonumber|select(isfinite and . > 0)) catch null) // null end) as $rate |
  def compact: if . >= 1000 then tok elif . >= 1 then round|tostring else fixed(2) end;
  (if $ARGS.named.mode=="footer" then
     if $rate then "left ($\($left*$rate|fixed(2)) / $\($cap*$rate|fixed(2)|rtrimstr(".00")))"
     else "left (\($left|compact) / \($cap|compact) cr)" end
   elif $rate then
     (if $unit=="usd" then "" else "≈" end) + "$\($left*$rate|compact)/$\($cap*$rate|compact)"
   else "\($left|compact)/\($cap|compact) cr" end) as $amount |
  "💰 \($label) \(100*$left/$cap|bar) \($amount)\($suffix)";
def context:
  (.model_context_window|numbers|select(. > 0)) as $cap |
  (.last_token_usage.total_tokens|numbers|select(. >= 0)) as $used |
  ([0,$cap-$used]|max) as $left |
  "🪟 Context \(100*$left/$cap|bar) left (\($left|tok) / \($cap|tok))";
# Snapshot values are authoritative for the displayed thread. Use the local
# rollout for the latest turn, optional pricing and individual spend limit.
def footer_usage:
  .params._meta["com.openai/codex-statusline-state"] as $s |
  $s.thread.usage as $u | $u.context as $c |
  ($ARGS.named.saved // {turn:empty_row, session:empty_row, limits:{}, info:{}}) |
  if ($u.total.total_input_tokens|type)=="number" then
    .session.tokens=($u.total.total_input_tokens + ($u.total.output_tokens // 0)) |
    .session.seen=true
  else . end |
  if ($u.cost.total_cost_usd|type)=="number" then .session.cost=$u.cost.total_cost_usd
  elif $ARGS.named.saved.session.seen!=true then .session.cost=null else . end |
  if $c.context_window_size and ($c.used_tokens or $c.used_percentage) then
    .info={model_context_window:$c.context_window_size,
      last_token_usage:{total_tokens:($c.used_tokens // ($c.context_window_size*$c.used_percentage/100|round))}}
  else . end |
  (first($s.account.rate_limits[]? | select(.limit_id=="codex") | .primary_limit,.secondary_limit |
    select(.window_minutes==300)) // null) as $window |
  if $window then .limits.primary=$window else . end;
if $ARGS.named.mode=="cache" then
  usage | {turn,session,info:{model_context_window:.info.model_context_window,last_token_usage:{total_tokens:.info.last_token_usage.total_tokens}},
    limits:{primary:.limits.primary,secondary:.limits.secondary,individual_limit:.limits.individual_limit}}
else
(if $ARGS.named.mode=="footer" then footer_usage else usage end) |
((.limits.individual_limit | spend("Budget"; "")) // null) as $live | [
  "🪙 " + (.turn|row("Turn")) + "  ·  " + (.session|row("Session")),
  (.info|context),
  (first(.limits.primary,.limits.secondary | objects | select(.window_minutes==300) | .used_percent | numbers)
    | "📊 5h      \(100-.|bar) left"),
  ($live // ($snapshot | spend("Budget"; "*"))),
  ($budget | objects | select(.month | strings | test("^[0-9]{4}-(0[1-9]|1[0-2])$")) |
   select(.month <= $month) | {limit,used:(if .month == $month then .spent else 0 end),unit:"usd"} |
   spend(if $live then "Manual" else "Budget" end; ""))
] | if $ARGS.named.mode=="footer" then {systemMessage:join("\n")}
else
  # Each desktop meter gets its own line, with the budget below context.
  def main_meter: startswith("🪟") or startswith("💰 Budget");
  [ (.[0] | sub("  ·  ";" ‹ ")),
    (.[1:][] | select(main_meter)),
    (.[1:][] | select(main_meter|not))
  ] | {systemMessage:join("\n")}
end
end
