# Coding Agent Usage Hook

See token counts and estimated USD costs after each turn in Codex or Claude Code. Both hooks show how much context and budget remain. Each bar starts full and drains as you use it. Bars are green at 50% remaining or above, yellow from 20% to 49%, and red below 20%.

## Examples

### Codex desktop

The usage panel above the message box shows tokens for the latest turn and the full session, followed by remaining context and budget.

![Codex desktop showing 18.4k tokens, 93% context left and 94% budget left](docs/images/codex-desktop.png)

<details>
<summary>Close-up of the blurred repository name in the desktop screenshot</summary>

![Blurred repository label in the Codex desktop message box](docs/images/repo-detail.png)

</details>

### Codex CLI

In the terminal, the summary appears below the response. The numbers in parentheses show the remaining amount and the total.

![Codex CLI showing 18.2k tokens, 240.2k of 258.4k context tokens left and $469.05 of $500 left](docs/images/codex-cli.png)

### Claude Code

The first status line sample sets the baseline. In this example, the turn shows zero tokens and the yellow bar shows 28% of the budget left.

![Claude Code showing the Stop hook summary with 100% context and $138.58 of $500 left](docs/images/claude-code.png)

### Sample output with pricing

When pricing is available, the hook also shows estimated costs.

```text
🪙 Turn 8.2k tok (≈$0.061)  ·  Session 42k tok (≈$0.284)
🪟 Context 🟩🟩🟩🟩🟩🟩⬜⬜⬜⬜ 62% left (159.3k / 258.4k)
💰 Budget  🟩🟩🟩🟩🟩🟩🟩🟩⬜⬜ 80% left ($80.00 / $100)
```

## Install

Use macOS or Linux with Git and Python 3.9+. Claude Code also needs Bash and jq (on macOS, `brew install jq`). Make sure your client can find these tools on PATH. These commands use the default client directories.

```sh
git clone https://github.com/trinhngocdieu/coding-agent-usage-hook.git
cd coding-agent-usage-hook
python3 install.py both
```

Replace `both` with `codex` or `claude` for just one client. Restart the client, review and approve the hook if prompted, then finish a turn. In Claude Code, allow a status line refresh before testing. To update, run `git pull --ff-only` and repeat the install command.

The installer copies scripts into `~/.codex/turn-usage/` and/or `~/.claude/turn-usage/`. It adds a Stop entry to `~/.codex/hooks.json` or `~/.claude/settings.json` and sets Claude's statusLine. Existing JSON files get a sibling backup before changes. Keep backups private. Each client is configured independently, Claude first when installing both.

**Already have a Claude status line?** The installer stops to protect it. The Claude hook needs its own status line to capture usage. To switch, save your settings, remove the existing top-level `statusLine` key and rerun. Otherwise install Codex alone. If migrating from an older usage script, also remove its Stop entry to avoid duplicates.

## How to read the numbers

- Codex reads the session transcript locally and subtracts cumulative token counters at turn boundaries. Cost uses the static rates in `codex.py`, including a 30-minute cache write assumption. Codex omits cost when pricing is unknown. Large transcripts can exceed the hook timeout.
- Claude Code context includes cached input. The percentage uses the [full window size](https://code.claude.com/docs/en/statusline#context-window-fields) and may differ from Claude’s auto-compact percentage. Turn estimates use differences between status line samples. A delayed refresh can shift usage to the next turn. The first sample sets the baseline.
- Neither script makes network requests. Claude stores selected usage fields and baselines in a local cache keyed by session ID. Stop cleans up cache files older than seven days. With monthly tracking enabled, a local ledger records timestamps and cost deltas.
- Estimates may differ from billing and exclude usage elsewhere. Check the provider's usage screen for actual charges.

## Automatic budget display

Start with the normal install command. No example amounts need to be entered. If the provider supplies no usable limit, the hook leaves out the budget line and keeps showing turn and session statistics.

- **Claude Code** checks each status line update for a monthly gateway spend limit. The [Claude status line fields](https://code.claude.com/docs/en/statusline#spend-limit-fields) require Claude Code and gateway v2.1.284 or later for USD amounts. They may take a few minutes to appear. A gateway limit may differ from account usage credits. The hook uses the gateway estimate directly without adding session costs again.
- **Codex** checks the transcript for an individual spend limit on each turn. It keeps credits and USD separate. The period may differ from a calendar month.
- On first Codex install, the installer also asks the signed-in Codex CLI for account limits via `codex app-server` (up to eight seconds). This may contact the provider. Add `--offline` to skip that lookup. If available, the installer saves only the figures, unit and reset time in `~/.codex/turn-usage/detected.json`. This fixed snapshot expires at reset. Delete it when switching accounts. A live spend limit can appear alongside a manual monthly budget because the periods may differ. A manual budget file takes priority over the install snapshot.

## Optional manual fallback

If Claude does not report a monthly limit, enter the amount already spent and your monthly limit in USD. For example, with $20 spent out of $100, run

```sh
bash ~/.claude/turn-usage/claude.sh credits 20 100
```

This adds subsequent measured costs and resets at the start of each local calendar month. Repeat to recalibrate. Set `USAGE_BAR_STYLE=plain` or `color` (ANSI) in the client's environment if colors render poorly.

For Codex, save a manual snapshot in `~/.codex/turn-usage/budget.json` with the current month and your own values.

```json
{"month":"2026-12","spent":20,"limit":100}
```

The snapshot stays fixed until you edit it and disappears next month.

## Remove or test

Run `python3 install.py both --remove` to unregister unchanged entries. Restart the clients. Scripts and local data remain in the two turn-usage directories. Delete those directories if you no longer need the data. Restore any previous custom status line from your saved settings.

Run `python3 test_hooks.py` from the checkout to test both clients with synthetic data in a temporary home.
