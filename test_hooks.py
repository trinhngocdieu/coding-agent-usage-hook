"""Smoke tests with synthetic events and an isolated home."""
import json
import os
import subprocess
import tempfile
from datetime import date
from pathlib import Path


with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp)
    env = dict(os.environ, HOME=tmp, USAGE_BAR_STYLE="plain")

    def run(command, data=None, success=True):
        result = subprocess.run(command, env=env, input=json.dumps(data), text=True, capture_output=True)
        assert (result.returncode == 0) == success, result.stderr
        return result.stdout

    def read(path):
        return json.loads(path.read_text())

    env.pop("NO_COLOR", None)
    install = ["python3", "install.py", "both"]
    settings = home / ".claude/settings.json"
    settings.parent.mkdir()
    settings.write_text('{"statusLine":{"command":"custom"}}')
    run(install, success=False)
    assert read(settings)["statusLine"]["command"] == "custom"
    existing = {"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "echo ok"}]}]}, "other": True}
    settings.write_text(json.dumps(existing))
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
    assert "Turn 1k tokens (≈$0.010)" in msg and "Session 2k" in msg and "Monthly" not in msg, msg
    (home / ".codex/turn-usage/budget.json").write_text(json.dumps({
        "month": date.today().strftime("%Y-%m"), "limit": 100, "spent": 20}))
    events[4]["payload"]["model"] = "unknown"
    events[5]["payload"]["info"].update(model_context_window=100, last_token_usage={"total_tokens": 13})
    transcript.write_text("".join(json.dumps(e) + "\n" for e in events))
    msg = invoke(hooks, payload)
    assert msg.splitlines() == [
        "🔹 Turn 1k tokens  ·  Session 2k tokens",
        "📊 Remaining   Context 87%",
        "💰 Monthly snapshot  ·  80% left (≈$80.00)",
    ], msg
    assert "unavailable" in invoke(hooks, {})

    for i in (0, 1, 2):
        data = {"session_id": "demo", "private": "omit", "cost": {"total_cost_usd": i/10},
                "context_window": {"total_input_tokens": i*100, "total_output_tokens": i*10,
                                   "used_percentage": 25}}
        assert "25% used" in invoke(settings, data, True)
        if i:
            msg = invoke(settings, {"session_id": "demo"})
            assert "Turn 110 tok ≈$0.100" in msg, msg
    assert "Session 220 tok" in msg
    assert "omit" not in (home / ".claude/turn-usage/cache/demo.json").read_text()
    run(install + ["--remove"])
    assert read(settings) == existing and read(hooks) == {}
    print("Passed")
