# Desktop fallback: keep numeric usage per request, never message bodies.
def count: type=="number" and .>=0 and floor==.;
def price($row; $u; $model):
  ($row.costUSD // $u.cost_usd) as $reported |
  ($u.cache_creation.ephemeral_5m_input_tokens // 0) as $short |
  ($u.cache_creation.ephemeral_1h_input_tokens // 0) as $long |
  if ($reported|type)=="number" and $reported>=0 then $reported
  elif $model=="claude-fable-5-2" and ($u.speed // "standard")=="standard"
       and ($u.service_tier // "standard")=="standard" and ($u.inference_geo // "global")=="global"
       and ($short|count) and ($long|count) and $short+$long==($u.cache_creation_input_tokens // 0)
  then (8*$u.input_tokens + 40*$u.output_tokens + 10*$short + 16*$long
        + 0.2*($u.cache_read_input_tokens // 0))/1000000
  else null end;
def prompt: type=="string" or (type=="array" and any(.[] | objects; .type=="text"));
def requests:
  reduce (inputs | fromjson? | objects | select((.isSidechain or .isMeta)|not)
    | select((.sessionId // .session_id // $sid)==$sid)) as $r
    ({turn:0,rows:{}};
     $r.message as $m |
     if $r.type=="user" and ($m.content|prompt) then .turn+=1
     elif $r.type=="assistant" and ($m.usage|type)=="object" then
       $m.usage as $u |
       [$u.input_tokens, ($u.cache_read_input_tokens // 0), ($u.cache_creation_input_tokens // 0)] as $in |
       if all($in[]; count) and ($u.output_tokens|count) then
         # Thinking, tool and text blocks can repeat a single API request.
         ($m.id // $r.requestId // $r.uuid // input_line_number | tostring) as $key |
         .rows[$key]={turn:.turn, tin:($in|add), tout:$u.output_tokens,
           cost:price($r;$u;$m.model),
           size:($u.context_window_size // (if $m.model=="claude-fable-5-2" then 1000000 else null end))}
       else . end
     else . end);
def totals:
  (if any(.[]; .cost==null) then "-" else (map(.cost)|add) end),
  (map(.tin)|add), (map(.tout)|add);
requests | .turn as $turn | [.rows[]] as $all |
($all | map(select(.turn==$turn))) as $current |
$current[-1] | select(. != null) |
[($current|totals), ($all|totals),
 if (.size|count) and .size>0 then
   ([0,.size-.tin]|max) as $free | (100*$free/.size|round), $free, .size
 else "-", "-", "-" end] | @tsv
