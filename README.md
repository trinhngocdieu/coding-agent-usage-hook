# 📊 Coding Agent Usage Hook

See how many tokens you used after each turn in **Claude Code** or **Codex**. The summary also shows how much context you have left, plus estimated costs and budget when available.

[Install](#install) · [Budget setup](#budget-setup) · [Update or remove](#maintenance)

## 👀 Example

The red box highlights the **Codex CLI status line**. This turn used **18.3k tokens**, bringing the session total to **36.6k**. The bars show **93% context** and **94% budget** remaining.

<a href="docs/images/codex-status-line.png"><img src="docs/images/codex-status-line.png" width="850" alt="Codex CLI with a red outline around the usage row below the prompt, showing 18.3k turn tokens, 36.6k session tokens, 93% context and 94% budget remaining"></a>

Claude Code CLI shows a similar live status line. In the desktop apps, after-turn notices show Context and Budget on separate lines. Each desktop bar uses one color based on the percentage left — 🟩 green at 50% or above, 🟨 yellow at 20–49%, and 🟥 red below 20%.

<a id="install"></a>
## 🚀 Install

Clone the repository and install the hooks for **Claude Code and Codex**.

```bash
git clone https://github.com/trinhngocdieu/coding-agent-usage-hook.git
cd coding-agent-usage-hook
bash install.sh
```

Restart your client, approve the hook if prompted and send a short message to see the summary.

**Requirements** — macOS or Linux with Git and Bash. The installer uses `jq` if available.

- **macOS** — If `jq` is missing, the installer uses Homebrew when available. Without Homebrew, it downloads the official [jq 1.8.2 release](https://github.com/jqlang/jq/releases/tag/jq-1.8.2) for Apple Silicon or Intel, verifies its SHA-256 checksum and saves it in `~/.local/share/coding-agent-usage-hook/bin/`. Both clients share this copy. No administrator access or shell configuration changes are needed.
- **Linux** — Install `jq` first or let the installer use apt-get, dnf, yum, pacman, apk, zypper or brew.

<details>
<summary>⚙️ Setup notes and backups</summary>

The installer copies scripts into `~/.claude/turn-usage/` or `~/.codex/turn-usage/`. It registers a Stop hook in `~/.claude/settings.json` or `~/.codex/hooks.json` and configures Claude’s `statusLine`. It backs up existing JSON files beside the originals. Keep those backups private. When installing both, Claude runs first.

The installer registers a status line for Claude Code CLI. To switch, save your settings, remove the existing top-level `statusLine` key and rerun the installer. The installer replaces its previous Codex registration automatically. Remove any unrelated legacy usage hooks separately to avoid duplicate summaries.

The installer adds a local MCP provider named `turn-usage` to `~/.codex/config.toml`. Restart Codex CLI to load it. If you already selected a custom provider, your selection is preserved. Use `/statusline` to manage the footer. The provider reads the displayed thread’s usage snapshot and checks its local transcript for the latest turn. The shared Stop hook stays silent while the footer is active and resumes after ten seconds without a refresh.

On the first Codex install, the installer checks account limits through `codex app-server`. This can contact the provider and take up to eight seconds. Add `--offline` to skip the account check and automatic package installation. This also disables background budget refresh until you run the installer again without `--offline`. Both `--offline` and `--remove` require an existing `jq` on your `PATH` or the private copy installed on macOS.

</details>

## 🔎 Read the summary

| Field | What it means |
| --- | --- |
| Turn | Tokens used for the latest exchange |
| Session | Total tokens used in this conversation |
| Context | Tokens still available in the context window, shown as remaining / capacity |
| Budget | Remaining money or credits, when known |
| ≈$ | Estimated cost when pricing is available |

Estimates can miss usage elsewhere. Check your provider’s dashboard for actual charges.

<a id="budget-setup"></a>
## 💰 Budget setup

Start with the default install. If the hook can’t find a limit, it skips the budget line. You can still track tokens and context.

- **Claude Code** checks the [status line](https://code.claude.com/docs/en/statusline#spend-limit-fields) for a monthly gateway limit. USD amounts require Claude Code and gateway v2.1.284 or later and can take a few minutes to appear. Gateway limits can differ from account credits.
- **Codex** checks the transcript for individual limits each turn. The meter shows the remaining balance, rounded for display. A trailing `*` marks a cached provider balance. If both a live limit and a manual budget exist, the second meter is labeled **Manual**.

Codex shows USD when available. When the cached Codex balance in `~/.codex/turn-usage/detected.json` expires, the next footer update or completed turn starts a background check through `codex app-server`. The new balance appears on a subsequent update. If the check fails, the expired value stays hidden and the hook retries on use in the next 15-minute window. Manual budgets and offline installs skip this check. Delete the cache when switching accounts.

For credit-based accounts, the default is compact credits. To see estimated dollars, divide your account’s dollar cap by its credit cap and save that rate in `~/.codex/turn-usage/usd-per-credit`. For example, **only if** $500 buys 12,500 credits, run `echo 0.04 > ~/.codex/turn-usage/usd-per-credit` and restart Codex. The CLI shows estimated dollars to the cent, such as `78% left ($391.53 / $500)`. Desktop rounds the estimate to `78% ≈$392/$500`. Remove the file when switching accounts.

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

The manual limit repeats each calendar month in your local time zone. The hook counts `spent` only for the specified month. In later months it shows 100% remaining until you update `month` and `spent`. This is a manual estimate. It does not track new spending or rewrite your file. A live provider limit still appears first. Remove `budget.json` to use the cached provider balance again.

</details>

<details>
<summary>🛠️ How usage is calculated and stored</summary>

- Claude Code CLI compares status line samples. The first sample sets the baseline, so the first turn can show zero tokens. A delayed refresh can move usage to the next turn. Context includes cached input and uses the [full window size](https://code.claude.com/docs/en/statusline#context-window-fields), so it can differ from the auto-compact percentage. The hook uses gateway estimates directly to avoid counting costs twice.
- Claude Desktop can use local transcript records when the status line is unavailable. The hook counts repeated blocks from one request once and estimates context and cost when it has enough information. Transcript estimates do not change the manual budget ledger.
- Codex compares cumulative token counts in the local transcript at turn boundaries. Large transcripts can exceed the hook timeout. Cost estimates use rates in `codex.jq` and assume 30-minute cache writes. Unknown prices are omitted.
- Codex can contact the provider to refresh an expired balance. Claude reads local data only. Claude caches usage and baselines by session ID. The Stop hook removes cache files older than seven days. Monthly tracking records timestamps and cost changes locally.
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

Restart your client after updating or removing hooks. Removal also deletes the unchanged Codex footer configuration block. Removal keeps the private macOS copy of `jq` and leaves scripts and local data in the two `turn-usage` directories. Delete them if you no longer need the data and restore any previous custom status line from your backup.
