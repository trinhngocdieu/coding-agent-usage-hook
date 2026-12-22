"""Read Claude Code JSONL locally. Emit only aggregate counters for claude.sh."""
import json
import sys
from pathlib import Path

# Standard USD per million tokens, in order: input, output, 5m/1h writes, reads.
# https://platform.claude.com/docs/en/about-claude/pricing
RATES = {"claude-fable-5-2": (8, 40, 10, 16, 0.20)}
WINDOWS = {"claude-fable-5-2": 1_000_000}


def count(value):
    return type(value) is int and value >= 0


def price(record, usage, model):
    explicit = record.get("costUSD", usage.get("cost_usd"))
    if type(explicit) in (float, int) and 0 <= explicit < float("inf"):
        return explicit
    if (model not in RATES or usage.get("speed") not in (None, "standard")
            or usage.get("service_tier") not in (None, "standard")
            or usage.get("inference_geo") not in (None, "global")):
        return None
    writes = usage.get("cache_creation") or {}
    amounts = (usage["input_tokens"], usage["output_tokens"],
               writes.get("ephemeral_5m_input_tokens", 0),
               writes.get("ephemeral_1h_input_tokens", 0),
               usage.get("cache_read_input_tokens", 0))
    if not all(map(count, amounts)) or sum(amounts[2:4]) != usage.get("cache_creation_input_tokens", 0):
        return None
    return sum(n * rate for n, rate in zip(amounts, RATES[model])) / 1_000_000


def summary(stream, sid):
    requests = {}
    turn = 0
    for line_number, line in enumerate(stream):
        try:
            row = json.loads(line)
        except (ValueError, RecursionError):
            continue
        if not isinstance(row, dict) or row.get("isSidechain") or row.get("isMeta"):
            continue
        if row.get("sessionId", row.get("session_id", sid)) != sid:
            continue
        message = row.get("message")
        if not isinstance(message, dict):
            continue
        if row.get("type") == "user":
            content = message.get("content")
            if isinstance(content, str) or (isinstance(content, list) and any(
                    isinstance(block, dict) and block.get("type") == "text" for block in content)):
                turn += 1
            continue
        usage = message.get("usage")
        if row.get("type") != "assistant" or not isinstance(usage, dict):
            continue
        inputs = [usage.get("input_tokens"), usage.get("cache_read_input_tokens", 0),
                  usage.get("cache_creation_input_tokens", 0)]
        output = usage.get("output_tokens")
        if not all(map(count, inputs)) or not count(output):
            continue
        # Thinking, text and tool blocks can repeat the same API request.
        key = message.get("id") or row.get("requestId") or row.get("uuid") or line_number
        model = message.get("model")
        capacity = usage.get("context_window_size") or WINDOWS.get(model)
        requests[key] = (turn, sum(inputs), output, price(row, usage, model), capacity)

    current = [item for item in requests.values() if item[0] == turn]
    if not current:
        return

    def totals(items):
        costs = [item[3] for item in items]
        cost = "-" if None in costs else f"{sum(costs):.9f}"
        return cost, sum(item[1] for item in items), sum(item[2] for item in items)

    _, used, _, _, size = current[-1]
    context = ("-", "-", "-")
    if count(size) and size:
        left = max(0, size - used)
        context = (int(100 * left / size + 0.5), left, size)
    print(*totals(current), *totals(requests.values()), *context, sep="\t")


if __name__ == "__main__":
    payload = json.load(sys.stdin)
    path = Path(payload.get("transcript_path") or "")
    if path.suffix == ".jsonl" and path.is_file():
        with path.open("rb") as stream:
            summary(stream, payload["session_id"])
