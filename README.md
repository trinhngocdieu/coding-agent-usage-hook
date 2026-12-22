# 📊 Coding Agent Usage Hook

See how many tokens you used after each turn in **Claude Code** or **Codex**. The summary also shows how much context you have left, plus estimated costs and budget when available.

[Support](#support) · [Install](#install) · [Budget setup](#budget-setup) · [Update or remove](#maintenance)

## 👀 Example

The summary appears after each turn. Available details depend on your client.

<a href="docs/images/claude-code-example.png"><img src="docs/images/claude-code-example.png" width="680" alt="Claude Code CLI showing 18.2k tokens used, 95% context left and 28% budget left"></a>

This edited example shows a turn that used **18.2k tokens**, with **95% context** and **28% budget** remaining.

<a id="support"></a>
## 🧩 Client support

| Client | Turn & session tokens | Context left | Cost | Budget |
| --- | --- | --- | --- | --- |
| Claude Code CLI | Status line | Status line | Reported estimate | Gateway or manual |
| Claude Desktop (Code tab) | Local transcript | Estimated with a known window | Reported or estimated for supported models | Manual when no gateway data |
| Codex CLI | Local transcript | When capacity is available | Known model rates | Account limit or manual |
| Codex desktop | Local transcript | When capacity is available | Known model rates | Account limit or manual |

**Claude Desktop** needs a local Code session that runs Stop hooks and provides a readable transcript. Regular Claude chats are outside the scope of this hook. Without usage records you may see only the budget.

<details>
<summary>How Desktop estimates work</summary>

When Claude’s status line data is unavailable, the hook reads the session transcript locally. It counts input, cached input and output tokens once per assistant request, including tool calls since the last user prompt. Reused context can count toward multiple requests. Context remaining uses only the latest request’s input.

The fallback uses an explicit window size or cost when available. For Claude Fable 5.2 it otherwise assumes a 1M window and estimates standard token costs using [Anthropic pricing](https://platform.claude.com/docs/en/about-claude/pricing), including cache reads and writes. Unknown values are omitted. Estimates can differ from enterprise billing and are not added to the manual spending ledger.

</details>

<a id="install"></a>
## 🚀 Install

You’ll need macOS or Linux, Git and Python 3.9+. For Claude Code, also install Bash and `jq` (`brew install jq` on macOS). Make sure your client can find them on `PATH`.

1. **Download the hooks.**

   ```sh
   git clone https://github.com/trinhngocdieu/coding-agent-usage-hook.git
   cd coding-agent-usage-hook
   ```

2. **Pick one install command.**

   | Client | Command |
   | --- | --- |
   | Claude Code | `python3 install.py claude` |
   | Codex | `python3 install.py codex` |
   | Both | `python3 install.py both` |

   Already using a custom Claude Code status line? The installer stops to protect it. See the setup notes below before switching.

3. **Restart your client** and approve the hook if prompted. In Claude Code CLI, wait for the status line to refresh. Send a short prompt such as `hi` and look for the summary below the response.

<details>
<summary>⚙️ Setup notes and backups</summary>

The installer copies scripts into `~/.claude/turn-usage/` or `~/.codex/turn-usage/`. It registers a Stop hook in `~/.claude/settings.json` or `~/.codex/hooks.json` and configures Claude’s `statusLine`. It backs up existing JSON files beside the originals. Keep those backups private. When installing both, Claude runs first.

The installer registers a status line for Claude Code CLI. To switch, save your settings, remove the existing top-level `statusLine` key and rerun the installer. Remove any older usage hook from the Stop list to avoid duplicate summaries.

On the first Codex install, the installer checks account limits through `codex app-server`. This can contact the provider and take up to eight seconds. Add `--offline` to skip the check.

</details>

## 🔎 Read the summary

| Field | What it means |
| --- | --- |
| Turn | Tokens used for the latest exchange |
| Session | Total tokens used in this conversation |
| Context | Tokens still available in the context window, shown as remaining / capacity |
| Budget | Money left out of the available budget, when known |
| ≈$ | Estimated cost when pricing is available |

Estimates can miss usage elsewhere. Check your provider’s dashboard for actual charges.

<a id="budget-setup"></a>
## 💰 Budget setup

Start with the default install. If the hook can’t find a limit, it skips the budget line. You can still track tokens and context.

- **Claude Code** checks the [status line](https://code.claude.com/docs/en/statusline#spend-limit-fields) for a monthly gateway limit. USD amounts require Claude Code and gateway v2.1.284 or later and can take a few minutes to appear. Gateway limits can differ from account credits.
- **Codex** checks the transcript for individual limits each turn. Credits and USD stay separate. A live limit and a monthly budget can appear together when their periods differ.

<details>
<summary>Set a budget manually</summary>

**Claude Code** — If there’s no monthly limit, enter the amount already spent followed by the monthly cap in USD. For example, if you’ve spent $20 out of $100, run

```sh
bash ~/.claude/turn-usage/claude.sh credits 20 100
```

The hook adds subsequent costs measured by the CLI status line and resets at the start of each local calendar month. Repeat the command to recalibrate.

**Codex** — Save the following in `~/.codex/turn-usage/budget.json`. Replace the month with the current month and use your own amounts.

```json
{"month":"2026-12","spent":20,"limit":100}
```

This snapshot stays fixed until you edit it and expires next month. It takes priority over the install snapshot in `~/.codex/turn-usage/detected.json`. That file stores only figures, units and reset time. It expires at reset. Delete it when switching accounts.

</details>

<details>
<summary>🛠️ How usage is calculated and stored</summary>

- Claude Code CLI compares status line samples. The first sample sets the baseline, so the first turn can show zero tokens. A delayed refresh can move usage to the next turn. Context includes cached input and uses the [full window size](https://code.claude.com/docs/en/statusline#context-window-fields), so it can differ from the auto-compact percentage. The hook uses gateway estimates directly to avoid counting costs twice.
- Codex compares cumulative token counts in the local transcript at turn boundaries. Large transcripts can exceed the hook timeout. Cost estimates use rates in `codex.py` and assume 30-minute cache writes. Unknown prices are omitted.
- Both hooks run locally without network requests. Claude caches usage and baselines by session ID. The Stop hook removes cache files older than seven days. Monthly tracking records timestamps and cost changes locally.
- If Claude’s bars render poorly, set `USAGE_BAR_STYLE=plain` or `USAGE_BAR_STYLE=color` (ANSI) in the client environment.

</details>

<a id="maintenance"></a>
## 🧰 Update or remove

Run these commands from the cloned folder. Replace `both` with `claude` or `codex` for a single client.

| Task | Command |
| --- | --- |
| Update | `git pull --ff-only && python3 install.py both` |
| Remove unchanged hook entries | `python3 install.py both --remove` |
| Test with synthetic data in a temporary home | `python3 test_hooks.py` |

Restart your client after updating or removing hooks. Removal leaves scripts and local data in the two `turn-usage` directories. Delete them if you no longer need the data and restore any previous custom status line from your backup.
