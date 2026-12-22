# Only replace exact registrations created by this installer.
def stop($cmd): {hooks: [{type:"command", command:$cmd, timeout:10}]};
"bash \"$HOME/.claude/turn-usage/claude.sh\"" as $claude |
{type:"command", command:($claude + " statusline")} as $status |
stop(if $client == "claude" then $claude + " stop" else "bash \"$HOME/.codex/turn-usage/codex.sh\"" end) as $entry |
stop("python3 \"$HOME/.codex/turn-usage/codex.py\"") as $old |
if length != 1 or (.[0]|type) != "object" then error("Expected one settings object") else .[0] end |
if has("hooks") and (.hooks|type) != "object" then error("Expected hooks object") else . end |
if (.hooks | objects | has("Stop")) // false then
  if (.hooks.Stop|type) != "array" then error("Expected hooks.Stop array") else . end
else . end |
(.hooks.Stop // []) as $before |
($before | map(select(. != $entry and ($client != "codex" or . != $old)))) as $others |
if $remove then
  (if $before != $others then
    .hooks.Stop = $others |
    if $others == [] then del(.hooks.Stop) else . end |
    if .hooks == {} then del(.hooks) else . end
  else . end) |
  if $client == "claude" and .statusLine == $status then del(.statusLine) else . end
else
  (if $client == "claude" then "/hooks/usage.sh" else "/hooks/usage-meter.py" end) as $legacy |
  if ($others | tostring | contains($legacy)) then error("Remove the legacy usage hook before migrating") else . end |
  if $client == "claude" then
    if has("statusLine") and .statusLine != $status then error("Existing statusLine. See README before changing it.") else . end |
    .statusLine = $status
  else . end |
  .hooks.Stop = ($others + [$entry])
end
