<p align="center">
  <img src="docs/images/cover.png" alt="claude-code-statusline" width="100%">
</p>

# ◆ claude-code-statusline

A beautiful, information-dense status line for [Claude Code](https://docs.anthropic.com/en/docs/claude-code) — the CLI tool by Anthropic.

Turn the blank status bar into a real-time dashboard: model, context usage with gradient progress bar, cost, duration, git branch, rate limits, and more.

## Preview

**Normal** — `medium` effort, context at 42%, boot cost dimmed grey, plenty of rate-limit capacity left

![Normal](docs/images/normal.svg)

**Warning** — `high` effort, context at 75%, boot cost yellow, rate limit at 48% remaining

![Warning](docs/images/warning.svg)

**Danger** — `max` effort with fast mode, context at 92%, boot cost red, on `main` with uncommitted changes (yellow branch + magenta dirty marker), rate limit critical

![Danger](docs/images/danger.svg)

**Startup** — `low` effort, otherwise clean, no noise

![Startup](docs/images/startup.svg)

## Features

| Feature | Description |
|---------|-------------|
| **Gradient progress bar** | True-color (24-bit) gradient from green → yellow → red. The percentage takes the colour of the bar's last cell. Falls back to ANSI 256 colors or ASCII automatically. |
| **Boot cost indicator** | Splits the bar into a dark-grey "boot" zone (boot percentage rounded to the nearest 10%): context already spent on `CLAUDE.md`, rules, memory, skills before you typed anything) and the gradient "chat" zone, with a percentage label to the bar's left, coloured by severity (hidden below 10%, grey 10–14%, yellow 15–19%, orange 20–24%, red 25%+). Not shown when unknown: if a session is reopened after its cache in `$TMPDIR` was lost (e.g. in a reboot), the boot cost is only known again after the next compaction. |
| **`/compact` detection** | The token count dropping by at least 20% between two replies resets the boot cost after a compaction, instead of holding a stale pre-compaction cost for the rest of the session. The snapshot is in tokens, so changing the auto-compact window mid-session does not disturb it. |
| **Smart hiding** | Zero values (`+0/-0`, `0m0s`, rate limits) are hidden. `$0.00` stays but dims. |
| **Dynamic cost colouring** | 4-tier gradient: grey below $1, green $1–10, yellow $10–50, red above $50. |
| **Git branch + dirty** | Shows branch name with a dirty marker (`*` / `Δ` / *nf-oct-file_diff*) for uncommitted changes. On `master`/`main`/`stable`/`trunk` the branch name turns yellow with a warning glyph, since working directly on one of these is usually a mistake worth noticing. Cached for 15 seconds to stay fast, keyed per working directory so concurrent sessions in different repos never clobber each other's snapshot. |
| **Rate limits** | 5-hour and 7-day *remaining* capacity (Claude Pro/Max only), each with its own gradient bar and a mathematically-rounded countdown to reset (e.g. "45m", "3h") instead of a bare "5h"/"7d" label. Red with a warning glyph when ≤ 10% left. On Fable (Claude Max only) the 7-day part shows only the countdown, since Fable has a separate weekly quota the payload doesn't expose, unless the overall limit has 5% or less left. |
| **Session duration** | Elapsed time compacts through days/weeks/months instead of capping at minutes+seconds, e.g. `1w3d 4h` or `1M2d 3h50m10s`. |
| **Agent / Worktree indicator** | `⚙ code-reviewer` or `⚙⎇ worktree:my-feature` (a distinct worktree icon alongside the agent one) — only when active. |
| **Remote Control indicator** | A magenta `⇄` (`RC` in ASCII) right after the brand glyph at the start of the first line — only while `/remote-control` is on for this session. The payload has no field for it, so the script reads `bridgeSessionId` from `<config dir>/sessions/<pid>.json`, ignoring files whose process is gone. |
| **Effort level + fast mode** | One `█` glyph after the model name, coloured along the gradient from `low` (green) to `max` (red); ANSI uses blue, green, yellow, magenta, red, and ASCII spells it `L` `M` `H` `!` `!!`. A yellow `»` (`>>` in ASCII, a lightning glyph with Nerd Font) follows when fast mode is on. Hidden when the model has no effort level. |
| **Context window size** | The auto-compact window that the bar and percentage are relative to, e.g. `400k` or `1M`. The payload has no field for it, so it is derived from the token count on every render, and matched against your saved `/autocompact` setting (from `<config dir>/settings.json`), the full window, and the default `400k`. If none matches, it shows an estimate with an error band, e.g. `435k (±7k)`, which narrows as the context fills up. The full window is hidden when already in the model name. |
| **Brand identity** | `◆` diamond in Anthropic purple (#7266EA). |
| **3-tier rendering** | True color → ANSI → ASCII. Works in any terminal. |
| **Adaptive line count** | Collapses onto a single line when the terminal is wide enough to fit everything, otherwise wraps to two, moving rate limits to the front of line 2 on narrow terminals so it doesn't flow off screen. |
| **Nerd Font support** | Optional: `` (time), `` (cost), `` (dirty marker) icons. Set `CLAUDE_STATUSLINE_NERDFONT=1`. |
| **Powerline separators** | Optional: `` arrows and a `` branch glyph. Set `CLAUDE_STATUSLINE_POWERLINE=1`. |
| **Crash-proof** | A global `ERR` trap and numeric-coercion on every JSON value flowing into arithmetic mean an unexpected failure falls back to a visible `─` instead of Claude Code rendering no status line at all. |
| **Injection-safe** | Untrusted fields (directory name, branch, agent/worktree name) are stripped of control characters and never escape-interpreted, so a maliciously named directory can't forge terminal control sequences. See [Security](#security). |
| **< 50ms** | Single `jq` call + cached git. No perceptible lag. |

## Installation

### Prerequisites

- [Claude Code](https://docs.anthropic.com/en/docs/claude-code) installed
- `jq` — install with `brew install jq` (MacOS) or `apt install jq` (Linux)

### Quick install

```bash
git clone https://github.com/whisperity/claude-code-statusline.git
cd claude-code-statusline
./install.sh
```

### Manual install

```bash
# 1. Copy the script
cp statusline.sh ~/.claude/statusline.sh
chmod +x ~/.claude/statusline.sh

# 2. Add to ~/.claude/settings.json
```

Add this to your `settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "~/.claude/statusline.sh"
  }
}
```

Restart Claude Code. The status line appears after your first interaction.

## Configuration

All configuration is via environment variables. Add them to your `~/.zshrc` or `~/.bashrc`:

| Variable | Default | Description |
|----------|---------|-------------|
| `CLAUDE_STATUSLINE_ASCII` | `0` | Set to `1` for pure ASCII mode (no Unicode) |
| `CLAUDE_STATUSLINE_NERDFONT` | `0` | Set to `1` to enable [Nerd Font](https://www.nerdfonts.com/) icons |
| `CLAUDE_STATUSLINE_POWERLINE` | follows NERDFONT | Set to `1` for Powerline arrow separators |
| `COLORTERM` | (system) | `truecolor` or `24bit` enables gradient progress bar |

Example:

```bash
# In ~/.zshrc
export CLAUDE_STATUSLINE_NERDFONT=1  # Enable Nerd Font icons + Powerline arrows
```

## How it works

Claude Code's `statusLine` hook sends a JSON payload to your script via stdin after every assistant response. The JSON contains the full session state — model, tokens, cost, git info, rate limits, etc.

This script:

1. **Single `jq` call** (~3ms) — parses all 22 fields at once
2. **Git cache** (~0ms on cache hit, ~40ms on refresh) — branch and dirty check cached for 15 seconds, keyed by a checksum of the working directory so concurrent sessions in different repos don't clobber each other's snapshot
3. **Smart assembly** — only non-zero sections are rendered
4. **`printf '%s'`** — colours are real ESC bytes already, so the final output is never escape-interpreted (see [Security](#security) below)

Total: **< 50ms** end-to-end.

### Available data from Claude Code

The status line receives [these JSON fields](https://code.claude.com/docs/en/statusline#available-data):

- `model.display_name` — current model
- `output_style.name` — first 4 characters, shown after the model name and effort, hidden when `default`
- `effort.level` — one bar glyph after the model name, coloured green → red from `low` to `max` (ANSI: blue, green, yellow, magenta, red; ASCII: `L` `M` `H` `!` `!!`); hidden when absent
- `fast_mode` — a lightning glyph (Nerd Font) or `»` (`>>` in ASCII) next to the effort glyph when on
- `session_id` — keys the boot-cost cache so concurrent sessions don't clobber each other, and finds this session's Remote Control state
- `context_window.used_percentage` — context usage (0-100), relative to the auto-compact window
- `context_window.total_input_tokens` — tokens in the context, for the boot cost, `/compact` detection, and deriving the auto-compact window
- `context_window.current_usage` — `null` before the first API call (which identifies a new session) and again right after `/compact`
- `context_window.context_window_size` — the model's full window, shown when it is also the auto-compact window
- `cost.total_cost_usd` — session cost
- `cost.total_duration_ms` — elapsed time
- `workspace.current_dir` — directory name, and the key of the git cache
- `worktree.branch` — branch name, before falling back to `git`
- `cost.total_lines_added/removed` — code changes
- `rate_limits.five_hour/seven_day.used_percentage` — rate limits
- `rate_limits.five_hour/seven_day.resets_at` — countdown to each window's reset
- `model.id` — finds the saved `/autocompact` setting of the model; on Fable, the overall 7-day limit shows only its reset countdown and `?` (Fable has its own, unexposed weekly quota)
- `worktree.name` — worktree indicator
- `agent.name` — subagent name
- ...and more. See the [official docs](https://code.claude.com/docs/en/statusline).

## Testing

.Run the test script to see all display modes:

```bash
chmod +x tests/mock.sh
./tests/mock.sh          # All scenarios
./tests/mock.sh normal   # Just normal state
./tests/mock.sh danger   # Just danger state
./tests/mock.sh boot     # Boot cost indicator (the split bar, and an unknown boot cost)
./tests/mock.sh window   # Auto-compact window label, and boot cost across window changes
./tests/mock.sh style    # Output style label after the model name
./tests/mock.sh effort   # Effort level glyphs and fast mode
./tests/mock.sh remote   # Remote Control indicator (on, off, stale PID)
./tests/mock.sh fable    # Fable: 7-day bar shows only `?` unless 5% or less remains
./tests/mock.sh primary  # Primary-branch warning (master/main/stable/trunk)
./tests/mock.sh ascii    # ASCII fallback
```

## Bash 3.2 compatibility

This script runs on MacOS's default `/bin/bash` 3.2 (`tests/mock.sh` passes under 3.2.57). Key design decisions:

- **No bash 4+ features** — no associative arrays, `mapfile`, or `${var,,}` case conversion. Indexed arrays, `+=`, and `printf -v` (bash 3.1+) are used.
- **Line-by-line `read`** — `jq` prints one field per line and each is read with its own `IFS= read -r`. Splitting one line on a whitespace `IFS` (such as tab) would collapse empty fields in every bash version and shift the rest.
- **Sentinel value in `jq`** — `$()` strips trailing newlines, which eats the last field if it's empty. The last `read` would then hit end-of-input and fail, tripping `set -e` and the `ERR` trap. A trailing `"END"` line prevents this.

## License

MIT — see [LICENSE](LICENSE).

## Credits

Originally built by [`@kcchien`](https://github.com/kcchien/claude-code-statusline), with [Claude Code](https://claude.ai/claude-code) (Opus 4.6, 1M context) in a single session. The status line was designed iteratively — from functional prototype to aesthetic dashboard — through collaborative conversation.

Inspired by the [official statusline documentation](https://code.claude.com/docs/en/statusline) and community projects like [ccstatusline](https://github.com/sirmalloc/ccstatusline) and [starship-claude](https://github.com/martinemde/starship-claude).

Several improvements in the fork of [`@whisperity`](https://github.com/whisperity/claude-code-statusline) were made with [Claude Code](https://claude.ai/claude-code) in follow-up sessions, along with backporting features only present as [pull requests](https://github.com/kcchien/claude-code-statusline/pulls) in the original repo, or created by [other community members on their forks](https://github.com/kcchien/claude-code-statusline/network).
