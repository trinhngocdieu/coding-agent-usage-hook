# Codex UI extensions v1. Keep labels neutral and color only usage meters.
def uri: "ui://turn-usage/footer";
def tint($color; $value): {type:"text",props:{color:$color},children:[$value]};
def segment:
  if test("[🟩🟨🟥⬜]") then
    capture("^(?<label>.+?) +(?<bar>[🟩🟨🟥⬜]+) (?<pct>[0-9]+%)(?<tail>.*)$") as $m |
    ["#ef4444","#f97316","#fb923c","#fbbf24","#facc15","#eabf15","#c4db22","#a3d635","#84cc16","#65c934"] as $palette |
    [$m.label+" ",
      (range(10) as $i | if $m.bar[$i:$i+1]=="⬜" then tint("status-metadata";"□")
                        else tint($palette[$i];"■") end),
      " ", tint((if $m.bar|contains("🟩") then "green" elif $m.bar|contains("🟨") then "yellow" else "red" end);$m.pct),$m.tail]
  else [.] end;
def tree:
  if $summary==null then null else
    ($summary.systemMessage | gsub("  ·  ";"\n") | split("\n")) as $lines |
    {type:"row",props:{gap:1,rowGap:0,wrap:"wrap"},children:[
      range($lines|length) as $i |
      {type:"text",children:((if $i==0 then [] else [tint("status-metadata";"‹ ")] end) + ($lines[$i]|segment))}
    ]}
  end;
def answer:
  if .method=="initialize" then {protocolVersion:"2025-06-18",capabilities:{tools:{},resources:{}},serverInfo:{name:"turn-usage",version:"1.0"}}
  elif .method=="ping" then {}
  elif .method=="tools/list" then {tools:[{name:"statusline",title:"Turn usage",description:"Display token usage and remaining context in the Codex footer.",
    inputSchema:{type:"object",properties:{}},_meta:{"openai/ui":{entrypoints:[{type:"statusline",resourceUri:uri}]}}}]}
  elif .method=="tools/call" and .params.name=="statusline" then {content:[{type:"text",text:uri}]}
  elif .method=="resources/list" then {resources:[{name:"footer",uri:uri,mimeType:"application/json"}]}
  elif .method=="resources/templates/list" then {resourceTemplates:[]}
  elif .method=="resources/read" and .params.uri==uri then {contents:[{uri:uri,mimeType:"application/json",text:(tree|tojson)}]}
  else null end;
select(has("id")) | {jsonrpc:"2.0",id} +
  (answer as $value | if $value==null then {error:{code:-32601,message:"Unknown request"}} else {result:$value} end)
