# 📊 Coding Agent Usage Hook

See how many tokens you used after each turn in **Claude Code** or **Codex**. The summary also shows how much context you have left, plus estimated costs and budget when available.

[Quick start](#quick-start) · [Budget setup](#budget-setup) · [Update or remove](#maintenance)

## 👀 Examples

Each bar shows **what’s left**. It gets shorter as you work. Select a preview to open the full screenshot.

### Claude Code

<a href="docs/images/claude-code.png"><img src="docs/images/claude-code-summary.png" width="600" alt="Claude Code with 100% context and 28% budget left"></a>

🟧 **28% of the budget remains** ($138.58 of $500). The first status line refresh sets the baseline, so the first turn can show zero tokens.

### Codex CLI

<a href="docs/images/codex-cli.png"><img src="docs/images/codex-cli-summary.png" width="600" alt="Codex CLI with 93% context and 14% budget left"></a>

🟥 **14% of the budget remains** ($69.05 of $500), even though there’s still plenty of room in the conversation.

### Codex desktop

<a href="docs/images/codex-desktop.png"><img src="docs/images/codex-desktop-summary.png" width="540" alt="Codex desktop with 93% context and 94% budget left"></a>

🟩 **94% of the budget remains** ($469.05 of $500). The summary appears above the message box.

| Remaining | Bar color |
| --- | --- |
| 50–100% | 🟩 Green |
| 20–49% | 🟧 Orange in these illustrations, 🟨 yellow in the hooks |
| Below 20% | 🟥 Red |

The screenshots use illustrative values and colors. [Repository names are blurred](docs/images/repo-detail.png).

<a id="quick-start"></a>
## 🚀 Quick start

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

3. **Restart your client** and approve the hook if prompted. In Claude Code, wait for the status line to refresh. Send a short prompt such as `hi` and look for the summary below the response.

<details>
<summary>⚙️ Setup notes and backups</summary>

The installer copies scripts into `~/.claude/turn-usage/` or `~/.codex/turn-usage/`. It registers a Stop hook in `~/.claude/settings.json` or `~/.codex/hooks.json` and configures Claude’s `statusLine`. It backs up existing JSON files beside the originals. Keep those backups private. When installing both, Claude runs first.

Claude needs its own status line to capture usage. To switch, save your settings, remove the existing top-level `statusLine` key and rerun the installer. Remove any older usage hook from the Stop list to avoid duplicate summaries.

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

The hook adds subsequent measured costs and resets at the start of each local calendar month. Repeat the command to recalibrate.

**Codex** — Save the following in `~/.codex/turn-usage/budget.json`. Replace the month with the current month and use your own amounts.

```json
{"month":"2026-12","spent":20,"limit":100}
```

This snapshot stays fixed until you edit it and expires next month. It takes priority over the install snapshot in `~/.codex/turn-usage/detected.json`. That file stores only figures, units and reset time. It expires at reset. Delete it when switching accounts.

</details>

<details>
<summary>🛠️ How usage is calculated and stored</summary>

- Claude Code compares status line samples. A delayed refresh can move usage to the next turn. Context includes cached input and uses the [full window size](https://code.claude.com/docs/en/statusline#context-window-fields), so it can differ from the auto-compact percentage. The hook uses gateway estimates directly to avoid counting costs twice.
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
