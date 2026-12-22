# 📊 Coding Agent Usage Hook

See how many tokens you used after each turn in **Claude Code** or **Codex**. The summary also shows how much context you have left, plus estimated costs and budget when available.

[Install](#install) · [Budget setup](#budget-setup) · [Update or remove](#maintenance)

## 👀 Example

Claude Code CLI refreshes a single status line as replies arrive. Narrow terminals use shorter meters and wrap whole sections. Claude Desktop shows a Stop notice when no status line is available. Codex CLI shows a live footer with the same icons and meters. Codex Desktop keeps the after-turn summary. Desktop notices show Context and Budget on separate lines. Each bar uses one color based on the percentage left — 🟩 green at 50% or above, 🟨 yellow at 20–49%, and 🟥 red below 20%.

<a href="docs/images/claude-code-example.png"><img src="docs/images/claude-code-example.png" width="680" alt="Claude Code CLI showing 18.2k tokens used, 95% context left and 28% budget left"></a>

This illustration uses the earlier Stop layout and shows a turn that used **18.2k tokens**, with **95% context** and **28% budget** remaining.

<a id="install"></a>
## 🚀 Install

From the cloned repository, install the hooks for **Claude Code and Codex** with one command.

```bash
bash install.sh
```

Restart your client, approve the hook if prompted and send a short message to see the summary.

**Requirements** — macOS or Linux with Bash and standard shell utilities. No Python is required. The installer skips `jq` if it’s already on your `PATH`. Otherwise, it installs `jq` through Homebrew on macOS or a supported package manager on Linux. You may be prompted for your password on Linux.

<details>
<summary>⚙️ Setup notes and backups</summary>

The installer copies scripts into `~/.claude/turn-usage/` or `~/.codex/turn-usage/`. It registers a Stop hook in `~/.claude/settings.json` or `~/.codex/hooks.json` and configures Claude’s `statusLine`. It backs up existing JSON files beside the originals. Keep those backups private. When installing both, Claude runs first.

The installer registers a status line for Claude Code CLI. To switch, save your settings, remove the existing top-level `statusLine` key and rerun the installer. The installer replaces its previous Python-based Codex registration automatically. Remove any unrelated legacy usage hooks separately to avoid duplicate summaries.

The installer adds a local MCP provider named `turn-usage` to `~/.codex/config.toml`. Restart Codex CLI to load it. If you already selected a custom provider, your selection is preserved. Use `/statusline` to manage the footer. The provider reads the displayed thread’s usage snapshot and checks its local transcript for the latest turn. The shared Stop hook stays silent while the footer is active and resumes after ten seconds without a refresh.

On the first Codex install, the installer checks account limits through `codex app-server`. This can contact the provider and take up to eight seconds. Add `--offline` to skip both the account check and automatic package installation. Both clients then require `jq` on your `PATH`.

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
- Claude Desktop can use local transcript records when the status line is unavailable. The hook counts repeated blocks from one request once and estimates context and cost when it has enough information. Transcript estimates do not change the manual budget ledger.
- Codex compares cumulative token counts in the local transcript at turn boundaries. Large transcripts can exceed the hook timeout. Cost estimates use rates in `codex.jq` and assume 30-minute cache writes. Unknown prices are omitted.
- Both hooks run locally without network requests. Claude caches usage and baselines by session ID. The Stop hook removes cache files older than seven days. Monthly tracking records timestamps and cost changes locally.
- For a monochrome Claude CLI status line, set `NO_COLOR=1` or `USAGE_BAR_STYLE=plain`. For Desktop, set `USAGE_BAR_STYLE=plain` or `USAGE_BAR_STYLE=color` (ANSI) in the client environment.

</details>

<a id="maintenance"></a>
## 🧰 Update or remove

Run these commands from the cloned folder.

| Task | Command |
| --- | --- |
| Update | `git pull --ff-only && bash install.sh` |
| Remove unchanged hook entries | `bash install.sh --remove` |
| Test with synthetic data in a temporary home | `bash test_hooks.sh` |

Restart your client after updating or removing hooks. Removal also deletes the unchanged Codex footer configuration block. Removal leaves scripts and local data in the two `turn-usage` directories. Delete them if you no longer need the data and restore any previous custom status line from your backup.
