import os
import sys
import json
from datetime import date
from pathlib import Path

# Standard short-context API reference rates per million tokens, 2026-12-08.
# Prices assume 30-minute cache writes. Source: developers.openai.com/api/docs/pricing
RATES = {
    "gpt-6.2-astra": (8, .40, 10, 40),
    "gpt-6.2-sol": (2, .10, 2.50, 10),
    "gpt-6-astra": (10, 1, 12.50, 50),
    "gpt-6.1-sol": (2, .10, 2.50, 10),
    "gpt-6.1-terra": (1, .05, 1.25, 5),
    "gpt-6-luna": (.10, .01, .125, .50),
}


def price(delta, model):
    inputs, cached, writes, outputs = delta
    ordinary = inputs - cached - writes
    rates = RATES.get(model)
    if not rates or ordinary < 0 or min(delta) < 0:
        return None
    return sum(n * r for n, r in zip((ordinary, cached, writes, outputs), rates)) / 1e6


def usage(path, target):
    info = {}
    limits = {}
    model = active = None
    totals = (0, 0, 0, 0)
    session_cost = turn_cost = 0.0
    session_tokens = turn_tokens = 0
    seen = turn_seen = False
    fields = ("input_tokens", "cached_input_tokens", "cache_write_input_tokens", "output_tokens")
    with Path(path).open("rb") as stream:
        for line in stream:
            if not any(marker in line for marker in (b'"token_count"', b'"task_started"', b'"turn_context"')):
                continue
            try:
                event = json.loads(line)
            except ValueError:
                continue
            p = event.get("payload") or {}
            if event.get("type") == "turn_context":
                model = p.get("model")
                continue
            if event.get("type") != "event_msg":
                continue
            if p.get("type") == "task_started":
                active = p.get("turn_id")
                model = None
                if not target or active == target:
                    turn_tokens, turn_cost, turn_seen = 0, 0.0, False
                continue
            if p.get("type") != "token_count":
                continue
            limits = p.get("rate_limits") or limits
            info = p.get("info") or info
            counts = info.get("total_token_usage")
            if not counts:
                continue
            new = tuple(counts.get(k, 0) for k in fields)
            n = counts["total_tokens"] - session_tokens
            if n or new != totals:
                delta = tuple(a - b for a, b in zip(new, totals))
                cost = price(delta, model)
                session_cost = None if None in (session_cost, cost) else session_cost + cost
                if active and (not target or active == target):
                    turn_tokens += n
                    turn_cost = None if None in (turn_cost, cost) else turn_cost + cost
                totals = new
            session_tokens = counts["total_tokens"]
            seen = True
            if active and (not target or active == target):
                turn_seen = True
    return info, limits, [
        token_row("🔹 Turn", turn_tokens, turn_cost, turn_seen),
        token_row("📚 Session", session_tokens, session_cost, seen),
    ]


def token_row(label, tokens, cost, seen):
    if not seen or tokens < 0:
        return f"{label} —"
    count = str(tokens)
    for divisor, suffix in ((1_000_000, "M"), (1_000, "k")):
        if tokens >= divisor:
            count = f"{tokens / divisor:.1f}".rstrip("0").rstrip(".") + suffix
            break
    estimate = "≈$—" if cost is None else f"≈${cost:.3f}"
    return f"{label} {count} tok {estimate}"


def report(info, limits, token_rows):
    details = list(token_rows)
    capacity = info.get("model_context_window")
    used = (info.get("last_token_usage") or {}).get("total_tokens")
    if capacity and used is not None:
        left = max(0, min(100, 100 * (1 - used / capacity)))
        details.append(f"🪟 Context left {left:.0f}%")

    windows = [limits.get(key) or {} for key in ("primary", "secondary")]
    for minutes, label in ((300, "5h"), (10080, "Weekly")):
        for window in windows:
            if window.get("window_minutes") == minutes and window.get("used_percent") is not None:
                left = max(0, min(100, 100 - window["used_percent"]))
                details.append(f"{label} left {left:.0f}%")
                break

    lines = [" | ".join(details)]
    # Optional manual snapshot, valid only during the specified calendar month.
    try:
        budget = json.loads(Path(__file__).with_name("budget.json").read_text())
        monthly_cap = float(budget["limit"])
        spent = float(budget["spent"])
        if budget["month"] != date.today().strftime("%Y-%m") or not (0 <= spent < float("inf") and 0 < monthly_cap < float("inf")):
            return lines[0]
        remaining = max(0, monthly_cap - spent)
    except (ValueError, TypeError, KeyError, OSError, OverflowError):
        return lines[0]
    percent = max(0, min(100, round(100 * remaining / monthly_cap)))
    filled = max(1, (percent + 10) // 20) if percent else 0
    full = "■" * filled
    empty = "□" * (5 - filled)
    label = f"{percent}%"
    if not os.environ.get("NO_COLOR"):
        color = 32 if percent >= 50 else 33 if percent >= 20 else 31
        full = f"\033[{color}m{full}\033[0m" if full else ""
        empty = f"\033[2m{empty}\033[0m" if empty else ""
        label = f"\033[{color}m{label}\033[0m"
    lines.append(f"💰 Monthly left (snapshot) {full}{empty} {label}  ≈${remaining:.2f}")
    return "\n".join(lines)


try:
    hook = json.load(sys.stdin)
    info, limits, rows = usage(hook["transcript_path"], hook.get("turn_id"))
    message = report(info, limits, rows)
except (ValueError, TypeError, KeyError, OSError, AttributeError):
    message = "📊 Usage unavailable for this turn"
print(json.dumps({"systemMessage": message}, ensure_ascii=False))
