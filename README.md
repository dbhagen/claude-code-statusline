# claude-code-statusline

A fast, rich, colorized [Claude Code](https://claude.com/claude-code) status line.
It reads the session JSON on stdin and prints a single line with your model,
session title, working directory, git state, a context-usage gauge, diff stats,
cost, and elapsed time — and it gracefully adapts to your terminal width and font.

```
󰂠 Opus 4.8 (1M)   …/Personal/syntony   main   󰘤 ▰▰▰▰▰▰▰▱▱▱ 73% free (54k/200k used)   42   7   0.12  1m35s
```

## Features

- **Model** — display name (or id), e.g. `Opus 4.8 (1M)`.
- **Session title** — the latest auto-generated title from the transcript (truncated).
- **Directory** — `$HOME` collapsed to `~`, last two path segments kept.
- **Git** — current branch plus a dirty-file count, or a clean checkmark.
- **Context gauge** — a 10-segment bar of *remaining* context, colored
  green/yellow/red, with `used k / limit k`. The window limit auto-switches to
  **1M** for `[1m]` models and **200k** otherwise.
- **Diff stats** — lines added / removed this session.
- **Cost & duration** — total USD and wall-clock time, when non-zero.
- **Output style** — shown only when not `default`.
- **Width-aware** — when the line would exceed `$COLUMNS`, low-priority
  segments are dropped in order (duration → cost → style → diff → git → title →
  dir); model + context are always kept. Falls back to a hard clip if the
  terminal is narrower than that.
- **Font-aware** — works with or without a Nerd Font, and with or without
  monospaced (single-cell) glyphs. See [Font modes](#font-modes).

It's fast: no network calls, just a single `jq` pass over the session JSON and a
`grep`/`tail` over the transcript tail.

## Requirements

- `bash`
- [`jq`](https://jqlang.github.io/jq/) — required (parses the session JSON).
- `git` — optional; only the git segment needs it.
- `perl` — optional; only used to measure double-width glyphs when you run a
  **non-monospaced** Nerd Font (`CLAUDE_STATUSLINE_MONO=0`). Falls back to a
  character count if absent.
- A [Nerd Font](https://www.nerdfonts.com/) — optional; only for the default
  `nerd` icon mode. Without one, use `ascii` mode (see below).

## Installation

1. Copy the script into your Claude Code config directory:

   ```sh
   curl -fsSL https://raw.githubusercontent.com/dbhagen/claude-code-statusline/main/statusline.sh \
     -o ~/.claude/statusline.sh
   chmod +x ~/.claude/statusline.sh
   ```

   (Or clone this repo and copy `statusline.sh` wherever you like.)

2. Point Claude Code at it. Add a `statusLine` block to your
   `~/.claude/settings.json`:

   ```json
   {
     "statusLine": {
       "type": "command",
       "command": "bash ~/.claude/statusline.sh",
       "padding": 0
     }
   }
   ```

   If you put the script somewhere else, change the path in `command`
   accordingly.

3. Start (or restart) Claude Code — the status line appears at the bottom.

You can sanity-check it from a shell without Claude Code by piping in a sample
payload:

```sh
echo '{"model":{"display_name":"Opus 4.8 (1M)","id":"claude-opus-4-8[1m]"},
       "workspace":{"current_dir":"'"$PWD"'"},
       "cost":{"total_lines_added":42,"total_lines_removed":7,
               "total_cost_usd":0.12,"total_duration_ms":95000}}' \
  | COLUMNS=$COLUMNS bash ~/.claude/statusline.sh; echo
```

## Font modes

Two independent knobs control how icons render. Both are **auto-detected** and
can be **overridden by environment variable**.

| Variable                   | Values        | Default          | Effect |
|----------------------------|---------------|------------------|--------|
| `CLAUDE_STATUSLINE_ICONS`  | `nerd`/`ascii`| auto-detected    | `nerd` uses Nerd Font glyphs + a powerline divider; `ascii` uses only ASCII / universally-available symbols (`◆ ≡ ● ✓ + - $ │ █ ░`), so it looks right in any monospace font. |
| `CLAUDE_STATUSLINE_MONO`   | `1`/`0`       | `1`              | Only relevant in `nerd` mode. `1` = glyphs are single-cell (a "… Nerd Font **Mono**" build). `0` = glyphs render double-width; the width-aware truncation counts each glyph as two columns so the line still fits. |

**Auto-detection:** if `CLAUDE_STATUSLINE_ICONS` is unset, the script picks
`ascii` when `TERM_PROGRAM=Apple_Terminal` (macOS Terminal.app ships without
Nerd Font support) and `nerd` everywhere else (Ghostty, iTerm2, WezTerm, Kitty,
VS Code, …). Override it whenever the guess is wrong.

To set a preference permanently, export it from your shell profile
(`~/.zshrc`, `~/.bashrc`, …):

```sh
export CLAUDE_STATUSLINE_ICONS=nerd   # or: ascii
export CLAUDE_STATUSLINE_MONO=0       # if your Nerd Font is NOT a "Mono" build
```

Quick comparison:

```sh
JSON='{"model":{"display_name":"Opus 4.8 (1M)","id":"x[1m]"},"workspace":{"current_dir":"'"$PWD"'"}}'
printf '%s' "$JSON" | CLAUDE_STATUSLINE_ICONS=nerd  bash statusline.sh; echo
printf '%s' "$JSON" | CLAUDE_STATUSLINE_ICONS=ascii bash statusline.sh; echo
```

## License

[MIT](LICENSE) © 2026 Daniel Hagen
