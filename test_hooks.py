"""Smoke tests with synthetic events and an isolated home."""
import json
import os
import shutil
import subprocess
import tempfile
from datetime import date
from pathlib import Path


if not shutil.which("jq"):
    raise SystemExit("Tests need jq installed. No packages will be installed during tests.")

with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp)
    env = dict(os.environ, HOME=tmp)

    def run(command, data=None, success=True):
        result = subprocess.run(command, env=env, input=json.dumps(data), text=True, capture_output=True)
        assert (result.returncode == 0) == success, result.stderr
        return result.stdout

    def read(path):
        return json.loads(path.read_text())

    env.pop("USAGE_BAR_STYLE", None)
    install = ["bash", "install.sh"]
    # Isolate package discovery from the host and simulate jq becoming available.
    package_home = home / "package-home"
    tools = package_home / "tools"
    tools.mkdir(parents=True)
    env["HOME"] = str(package_home)
    for name in ("bash", "python3", "dirname"):
        (tools / name).symlink_to(shutil.which(name))
    brew = tools / "brew"
    brew.write_text("""#!/bin/sh
echo "$@" >> "$HOME/packages"
echo '#!/bin/sh' > "$HOME/tools/jq"
/bin/chmod +x "$HOME/tools/jq"
""")
    brew.chmod(0o700)
    original_path = env["PATH"]
    env["PATH"] = str(tools)
    run(install + ["claude", "--offline"], success=False)
    run(install + ["claude", "--remove"])
    run(install + ["codex", "--offline"])
    run(install + ["codex", "--remove"])
    assert not (package_home / "packages").exists()
    run(install + ["claude"])
    run(install + ["claude"])
    assert (package_home / "packages").read_text().splitlines() == ["install jq"]
    run(install + ["claude", "--remove"])
    env["PATH"] = original_path
    env["HOME"] = tmp
    settings = home / ".claude/settings.json"
    settings.parent.mkdir()
    settings.write_text('{"statusLine":{"command":"custom"}}')
    run(install, success=False)
    assert read(settings)["statusLine"]["command"] == "custom"
    existing = {"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "echo ok"}]}]}, "other": True}
    settings.write_text(json.dumps(existing))
    # Never invoke a real account lookup in tests.
    cli = home / "codex"
    cli.write_text("""#!/bin/sh
read -r init
echo '{"id":0,"result":{}}'
read -r ready
read -r query
echo '{"id":1,"result":{"rateLimits":{"individualLimit":{"limit":"100","used":"30","unit":"usd","resetsAt":4102444800}}}}'
""")
    cli.chmod(0o700)
    env["PATH"] = tmp + os.pathsep + env["PATH"]
    run(install)
    run(install)
    hooks = home / ".codex/hooks.json"
    assert len(read(settings)["hooks"]["Stop"]) == 2
    assert len(read(hooks)["hooks"]["Stop"]) == 1

    def invoke(path, data, status=False):
        config = read(path)
        entry = config["statusLine"] if status else config["hooks"]["Stop"][-1]["hooks"][0]
        output = run(["sh", "-c", entry["command"]], data)
        return output if status else json.loads(output)["systemMessage"]

    transcript = home / "events.jsonl"
    events = []
    for i in (1, 2):
        events.extend([
            {"type": "event_msg", "payload": {"type": "task_started", "turn_id": str(i)}},
            {"type": "turn_context", "payload": {"model": "gpt-6-astra"}},
            {"type": "event_msg", "payload": {"type": "token_count", "info": {
                "total_token_usage": {"total_tokens": i*1000, "input_tokens": i*1000}}}},
        ])
    transcript.write_text("".join(json.dumps(e) + "\n" for e in events))
    payload = {"transcript_path": str(transcript), "turn_id": "2"}
    msg = invoke(hooks, payload)
    assert "Turn 1k tok (≈$0.010)" in msg and "Session 2k" in msg and "Budget" not in msg, msg
    assert "70% left ($70.00 / $100)" in msg, msg
    (home / ".codex/turn-usage/detected.json").write_text('{"limit":"100","used":"30","resetsAt":1}')
    events[5]["payload"]["rate_limits"] = {"individual_limit": {"limit":"200","used":"50"}}
    transcript.write_text("".join(json.dumps(e) + "\n" for e in events))
    assert "75% left (150.00 / 200 credits)" in invoke(hooks, payload)
    events[5]["payload"]["rate_limits"] = {"secondary": {"window_minutes":10080, "used_percent":8}}
    (home / ".codex/turn-usage/budget.json").write_text(json.dumps({
        "month": date.today().strftime("%Y-%m"), "limit": 100, "spent": 20}))
    events[4]["payload"]["model"] = "unknown"
    events[5]["payload"]["info"].update(model_context_window=100, last_token_usage={"total_tokens": 13})
    transcript.write_text("".join(json.dumps(e) + "\n" for e in events))
    msg = invoke(hooks, payload)
    assert msg.splitlines() == [
        "🪙 Turn 1k tok  ·  Session 2k tok",
        "🪟 Context 🟩🟩🟩🟩🟩🟩🟩🟩🟩⬜ 87% left (87 / 100)",
        "💰 Budget  🟩🟩🟩🟩🟩🟩🟩🟩⬜⬜ 80% left ($80.00 / $100)",
    ], msg
    limits = events[5]["payload"]["rate_limits"]
    limits["primary"] = {"window_minutes": 300, "used_percent": 30}
    limits["individual_limit"] = {"limit": "200", "used": "50", "unit": "usd"}
    transcript.write_text("".join(json.dumps(e) + "\n" for e in events))
    msg = invoke(hooks, payload)
    assert "5h      🟩🟩🟩🟩🟩🟩🟩⬜⬜⬜ 70%" in msg and "92%" not in msg and "80% left ($80.00 / $100)" in msg, msg
    for percent, color in [(0, "🟥"), (19, "🟥"), (20, "🟨"), (49, "🟨"), (50, "🟩"), (100, "🟩")]:
        events[5]["payload"]["info"]["last_token_usage"]["total_tokens"] = 100 - percent
        transcript.write_text("".join(json.dumps(e) + "\n" for e in events))
        row = invoke(hooks, payload).splitlines()[1]
        assert row == f"🪟 Context {color * round(percent / 10)}{'⬜' * (10 - round(percent / 10))} {percent}% left ({percent} / 100)", row
    example = "🪟 Context 🟩🟩🟩🟩🟩🟩🟩⬜⬜⬜ 68% left (136k / 200k)"
    events[5]["payload"]["info"].update(model_context_window=200000, last_token_usage={"total_tokens": 64000})
    transcript.write_text("".join(json.dumps(e) + "\n" for e in events))
    assert example in invoke(hooks, payload)
    assert "unavailable" in invoke(hooks, {})

    for i in (0, 1, 2):
        data = {"session_id": "demo", "private": "omit", "cost": {"total_cost_usd": i/10},
                "context_window": {"total_input_tokens": i*100, "total_output_tokens": i*10,
                                   "used_percentage": 25}}
        assert "Context 75% left" in invoke(settings, data, True)
        if i:
            msg = invoke(settings, {"session_id": "demo"})
            assert "Turn 110 tok (≈$0.100)" in msg, msg
    assert "Session 220 tok" in msg
    assert "omit" not in (home / ".claude/turn-usage/cache/demo.json").read_text()
    data["rate_limits"] = {"seven_day": {"used_percentage":8}, "spend_limit": {"period":"monthly", "used_usd":25, "limit_usd":100}}
    assert "92%" not in invoke(settings, data, True)
    monthly = invoke(settings, data)
    assert monthly.splitlines() == [
        "",  # Claude prints "Stop says:" before the message.
        "🪙 Turn 0 tok (≈$0.000)  ·  Session 220 tok (≈$0.200)",
        "🪟 Context 🟩🟩🟩🟩🟩🟩🟩🟩⬜⬜ 75% left",
        "💰 Budget  🟩🟩🟩🟩🟩🟩🟩🟩⬜⬜ 75% left ($75.00 / $100)",
    ], monthly
    data["context_window"]["used_percentage"] = 85
    data["rate_limits"]["spend_limit"]["used_usd"] = 73
    invoke(settings, data, True)
    low = invoke(settings, data)
    assert "🟥🟥⬜⬜⬜⬜⬜⬜⬜⬜ 15% left" in low and "🟨🟨🟨⬜⬜⬜⬜⬜⬜⬜ 27%" in low, low
    data["rate_limits"]["spend_limit"]["period"] = "weekly"
    invoke(settings, data, True)
    assert "Budget" not in invoke(settings, data)
    run(["bash", str(home / ".claude/turn-usage/claude.sh"), "credits", "20", "100"])
    assert "$80.00" in invoke(settings, data)
    # The client percentage can refer to the smaller auto-compact window.
    window = data["context_window"]
    window.update(context_window_size=200000, used_percentage=40, current_usage={
        "input_tokens": 4000, "cache_creation_input_tokens": 10000,
        "cache_read_input_tokens": 50000, "output_tokens": 999})
    assert "Context 68% left (136k / 200k)" in invoke(settings, data, True)
    assert example in invoke(settings, data)
    window.update(current_usage=None, total_input_tokens=64000)
    assert "Context 68% left (136k / 200k)" in invoke(settings, data, True)
    window.update(context_window_size=0)
    assert "Context 60% left" in invoke(settings, data, True)
    window.update(remaining_percentage=27)
    assert "Context 27% left" in invoke(settings, data, True)
    window.update(context_window_size=100, total_input_tokens=101)
    data["rate_limits"]["spend_limit"].update(period="monthly", limit_usd=99.50, used_usd=110)
    invoke(settings, data, True)
    empty = invoke(settings, data)
    assert "0% left (0 / 100)" in empty and "0% left ($0.00 / $99.50)" in empty, empty
    # No status line on Desktop. Count tool calls but not duplicate blocks.
    log = home / "desktop.jsonl"
    desktop = {"session_id": "desktop", "transcript_path": str(log)}
    prompt = {"type": "user", "message": {"content": "hello"}}
    def reply(key, model="claude-fable-5-2"):
        return {"type": "assistant", "sessionId": "desktop", "message": {
            "id": key, "model": model, "usage": {
                "input_tokens": 1000, "output_tokens": 100, "cache_read_input_tokens": 10000,
                "cache_creation_input_tokens": 1000, "cache_creation": {
                    "ephemeral_1h_input_tokens": 500, "ephemeral_5m_input_tokens": 500}}}}

    rows = [prompt, reply("a"), prompt, reply("b"), reply("b"),
            {"type": "user", "message": {"content": [{"type": "tool_result"}]}},
            reply("c"), dict(reply("d"), isSidechain=True), dict(reply("e"), sessionId="other")]
    log.write_text("".join(json.dumps(row) + "\n" for row in rows) + "{")
    message = invoke(settings, desktop)
    assert message.startswith("🪙 Turn 24.2k tok (≈$0.054)  ·  Session 36.3k tok (≈$0.081)"), message
    assert "99% left (988k / 1M)" in message and "$80.00" in message
    assert invoke(settings, desktop) == message
    assert not (home / ".claude/turn-usage/cache/desktop.turn").exists()
    log.write_text(json.dumps(reply("z", "unknown")))
    assert invoke(settings, desktop).startswith("🪙 Turn 12.1k tok  ·  Session 12.1k tok\n💰")
    log.write_text("bad data")
    assert invoke(settings, desktop).startswith("💰")
    log.unlink()
    assert invoke(settings, desktop).startswith("💰")
    assert invoke(settings, dict(desktop, session_id="demo")).startswith("\n🪙")
    run(install + ["--remove"])
    assert read(settings) == existing and read(hooks) == {}
    print("Passed")
