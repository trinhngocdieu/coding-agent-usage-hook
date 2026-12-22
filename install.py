"""Install or remove the per-user hook registration."""
import argparse
import json
import os
import shutil
import tempfile
import subprocess
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent


def write(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
        tmp.write(data)
    os.replace(tmp.name, path)


def read_codex_limit():
    """Ask the installed CLI once, using its own signed-in account."""
    requests = [
        ("initialize", {"clientInfo": {"name": "turn-usage", "version": "1"}}),
        ("account/rateLimits/read", {"excludeResetCreditDetails": True}),
    ]
    with subprocess.Popen(
        ["codex", "app-server"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL, text=True, cwd=Path.home(),
    ) as proc:
        timer = threading.Timer(8, proc.kill)
        timer.start()
        try:
            for index, (method, params) in enumerate(requests):
                request = dict(id=index, method=method, params=params)
                print(json.dumps(request), file=proc.stdin, flush=True)
                for line in proc.stdout:
                    reply = json.loads(line)
                    if reply.get("id") == index:
                        break
                else:
                    return None
                if "error" in reply:
                    return None
                if index == 0:
                    print('{"method":"initialized"}', file=proc.stdin, flush=True)
            return reply["result"]["rateLimits"].get("individualLimit")
        finally:
            timer.cancel()
            proc.kill()


def detect_codex(folder):
    if (folder / "budget.json").exists() or not shutil.which("codex"):
        return
    try:
        limit = read_codex_limit()
        if limit and limit["resetsAt"] > time.time() and limit["limit"] != "unlimited":
            fields = {k: limit[k] for k in ("limit", "used", "resetsAt", "unit") if k in limit}
            write(folder / "detected.json", json.dumps(fields).encode())
            print("Saved Codex spend limit snapshot.")
            return
    except (OSError, AttributeError, KeyError, TypeError, ValueError):
        pass
    print("Codex limit unavailable. The hook will check each turn.")


def ensure_jq(offline):
    if shutil.which("jq"):
        return
    if offline:
        raise SystemExit("Offline installation requires jq on PATH. Install jq or retry without --offline.")

    commands = {
        "darwin": [["brew", "install", "jq"]],
        "linux": [
            ["apt-get", "install", "-y", "jq"],
            ["dnf", "install", "-y", "jq"],
            ["yum", "install", "-y", "jq"],
            ["pacman", "-S", "--needed", "--noconfirm", "jq"],
            ["apk", "add", "jq"],
            ["zypper", "--non-interactive", "install", "jq"],
            ["brew", "install", "jq"],
        ],
    }
    command = next((cmd for cmd in commands.get(sys.platform, []) if shutil.which(cmd[0])), None)
    retry = "Install jq, make sure it is on PATH, then rerun bash install.sh."
    if not command:
        raise SystemExit("No supported package manager found. " + retry)
    if command[0] != "brew" and os.geteuid() != 0:
        if not shutil.which("sudo"):
            raise SystemExit("Installing jq requires administrator privileges. " + retry)
        command = ["sudo", *command]
    print("Installing missing Claude Code dependency:", *command, flush=True)
    try:
        subprocess.run(command, check=True)
    except (OSError, subprocess.CalledProcessError):
        raise SystemExit("Could not install jq. " + retry)
    if not shutil.which("jq"):
        raise SystemExit(retry)


def configure(client, remove, detect=True):
    claude = client == "claude"
    home = Path.home() / ("." + client)
    config = home / ("settings.json" if claude else "hooks.json")
    folder = home / "turn-usage"
    script = folder / ("claude.sh" if claude else "codex.py")
    run = 'bash "$HOME/.claude/turn-usage/claude.sh"' if claude else 'python3 "$HOME/.codex/turn-usage/codex.py"'
    stop = {"hooks": [{"type": "command", "command": run + (" stop" if claude else ""), "timeout": 10}]}
    status = {"type": "command", "command": run + " statusline"}
    if config.is_symlink():
        raise SystemExit(f"Please edit symlinked settings manually: {config}")
    original = config.read_bytes() if config.exists() else b"{}"
    settings = json.loads(original)
    before = json.dumps(settings)
    if remove:
        stops = settings.get("hooks", {}).get("Stop", [])
        if stop in stops:
            stops.remove(stop)
            if not stops:
                del settings["hooks"]["Stop"]
                if not settings["hooks"]:
                    del settings["hooks"]
        if claude and settings.get("statusLine") == status:
            del settings["statusLine"]
    else:
        stops = settings.setdefault("hooks", {}).setdefault("Stop", [])
        if not isinstance(stops, list):
            raise SystemExit(f"Expected an array at hooks.Stop in {config}")
        legacy = "/hooks/usage.sh" if claude else "/hooks/usage-meter.py"
        if legacy in json.dumps(stops):
            raise SystemExit(f"Existing usage hook in {config}. Remove its Stop entry before migrating.")
        if claude:
            if settings.setdefault("statusLine", status) != status:
                raise SystemExit(f"Existing statusLine in {config}. See README before changing it.")
            ensure_jq(offline=not detect)
        if stop not in stops:
            stops.append(stop)
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        first_install = not script.exists()
        if claude:
            helper = ROOT / "claude_transcript.py"
            write(folder / helper.name, helper.read_bytes())
        write(script, (ROOT / script.name).read_bytes())
        if first_install and not claude and detect:
            detect_codex(folder)
    if json.dumps(settings) != before:
        if config.exists():
            with tempfile.NamedTemporaryFile(dir=home, prefix=config.name + ".backup-", delete=False) as backup:
                backup.write(original)
                print("Backup", backup.name)
        write(config, (json.dumps(settings, indent=2, ensure_ascii=False) + "\n").encode())
    print(client, "unregistered" if remove else "installed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("client", nargs="?", default="both", choices=["codex", "claude", "both"])
    parser.add_argument("--remove", action="store_true")
    parser.add_argument("--offline", action="store_true", help="Skip jq installation and the Codex account lookup")
    args = parser.parse_args()
    for name in (["claude", "codex"] if args.client == "both" else [args.client]):
        configure(name, args.remove, not args.offline)
