#!/usr/bin/env bash
# Claude Code custom status line.
# Reads the session JSON on stdin and prints a single rich, colorized line.
# Fast: no network, single grep+jq over the transcript tail for context usage.

input=$(cat)

# --- ANSI helpers ---------------------------------------------------------
DIM='\033[2m'; B='\033[1m'; R='\033[0m'
CYAN='\033[38;5;44m'; BLUE='\033[38;5;39m'; MAG='\033[38;5;170m'
GREEN='\033[38;5;78m'; YELLOW='\033[38;5;221m'; RED='\033[38;5;203m'
GREY='\033[38;5;245m'; ORANGE='\033[38;5;215m'
# --- Icon set & font mode (option + detection) ---------------------------
# Two knobs, both overridable by env var, with sensible auto-detection:
#
#   CLAUDE_STATUSLINE_ICONS = nerd | ascii
#       nerd  -> Nerd Font glyphs (default on capable terminals)
#       ascii -> plain ASCII/BMP symbols only, for terminals lacking a
#                patched Nerd Font (nothing here needs the PUA range)
#
#   CLAUDE_STATUSLINE_MONO  = 1 | 0     (only relevant when ICONS=nerd)
#       1 -> glyphs are single-cell  ("... Nerd Font Mono"); the default
#       0 -> glyphs render double-width; the width-aware truncation below
#            counts each glyph as two columns so the line still fits
#
# Each I_* icon carries its own trailing space when present (and is empty
# when a segment needs no marker), so templates concatenate icon+value
# directly and an absent icon leaves no stray gap.
icons="${CLAUDE_STATUSLINE_ICONS:-}"
if [ -z "$icons" ]; then
  # Detection: Apple's Terminal.app ships without Nerd Font support, while
  # most other modern terminals (Ghostty, iTerm2, WezTerm, Kitty, VS Code)
  # are routinely paired with one. Override via CLAUDE_STATUSLINE_ICONS.
  case "${TERM_PROGRAM:-}" in
    Apple_Terminal) icons=ascii ;;
    *)              icons=nerd  ;;
  esac
fi

GLYPH_WIDE=0   # 1 => icon glyphs occupy two display columns (non-Mono Nerd Font)
if [ "$icons" = nerd ]; then
  I_MODEL='󰂠 '  # nf-md-robot
  I_TITLE=' '      # nf-fa-tag
  I_DIR=' '        # nf-fa-folder
  I_BRANCH=' '     # nf-pl-branch
  I_DIRTY=' '      # nf-fa-pencil
  I_CLEAN=''       # nf-fa-check (standalone, no trailing value)
  I_CTX='󰘤 '    # nf-md-gauge
  I_ADD=' '        # nf-fa-plus_circle
  I_DEL=' '        # nf-fa-minus_circle
  I_COST=' '       # nf-fa-dollar
  I_TIME=' '       # nf-fa-clock_o
  I_STYLE=' '      # nf-fa-lightbulb_o
  SEP_GLYPH=''     # nf-pl-left_soft_divider
  BAR_ON='▰'; BAR_OFF='▱'
  [ "${CLAUDE_STATUSLINE_MONO:-1}" = 0 ] && GLYPH_WIDE=1
else
  # ASCII / no-Nerd-Font fallback. Every char below is ASCII or a
  # universally-available single-width BMP symbol -- no patched font needed.
  I_MODEL='◆ '
  I_TITLE='≡ '
  I_DIR=''
  I_BRANCH=''
  I_DIRTY='● '
  I_CLEAN='✓'
  I_CTX=''
  I_ADD='+'
  I_DEL='-'
  I_COST='$'
  I_TIME=''
  I_STYLE='* '
  SEP_GLYPH='│'
  BAR_ON='█'; BAR_OFF='░'
fi
SEP="${GREY}${SEP_GLYPH}${R}"   # soft divider between segments

# --- Parse the session JSON ----------------------------------------------
# Newline-delimited (one field per line) + per-line `read` so that EMPTY
# fields are preserved — a tab/space IFS would collapse them and shift cols.
{
  IFS= read -r model
  IFS= read -r cwd
  IFS= read -r project_dir
  IFS= read -r version
  IFS= read -r style
  IFS= read -r transcript
  IFS= read -r added
  IFS= read -r removed
  IFS= read -r cost
  IFS= read -r dur
} < <(
  printf '%s' "$input" | jq -r '
    (.model.display_name // .model.id // "Claude"),
    (.workspace.current_dir // .cwd // "."),
    (.workspace.project_dir // .cwd // "."),
    (.version // ""),
    (.output_style.name // "default"),
    (.transcript_path // ""),
    (.cost.total_lines_added // 0),
    (.cost.total_lines_removed // 0),
    (.cost.total_cost_usd // 0),
    (.cost.total_duration_ms // 0)'
)
# Numeric guards (in case a field arrives non-numeric/empty).
case "$added"   in ''|*[!0-9]*) added=0 ;; esac
case "$removed" in ''|*[!0-9]*) removed=0 ;; esac
case "$dur"     in ''|*[!0-9]*) dur=0 ;; esac
model_id=$(printf '%s' "$input" | jq -r '.model.id // ""')

# --- Directory (collapse $HOME to ~, keep last 2 segments) ---------------
dir_disp="${cwd/#$HOME/\~}"
IFS='/' read -ra _seg <<< "$dir_disp"
n=${#_seg[@]}
if [ "$n" -le 3 ]; then
  dir_short="$dir_disp"
else
  dir_short="…/${_seg[n-2]}/${_seg[n-1]}"
fi
[ -z "$dir_short" ] && dir_short="$dir_disp"

# --- Session title (last ai-title entry in the transcript) ---------------
title=""
if [ -n "$transcript" ] && [ -f "$transcript" ]; then
  title=$(grep '"ai-title"' "$transcript" 2>/dev/null | tail -1 \
          | jq -r '.aiTitle // empty' 2>/dev/null)
fi

# --- Git branch + dirty count --------------------------------------------
git_part=""
if git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch=$(git -C "$cwd" symbolic-ref --short HEAD 2>/dev/null \
           || git -C "$cwd" rev-parse --short HEAD 2>/dev/null)
  dirty=$(git -C "$cwd" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
  if [ "$dirty" -gt 0 ]; then
    git_part=" ${SEP} ${MAG}${I_BRANCH}${branch}${R} ${YELLOW}${I_DIRTY}${dirty}${R}"
  else
    git_part=" ${SEP} ${MAG}${I_BRANCH}${branch}${R} ${GREEN}${I_CLEAN}${R}"
  fi
fi

# --- Context usage from transcript ---------------------------------------
# Window limit: 1M for [1m] models, else 200k.
case "$model_id" in
  *1m*|*\[1m\]*) limit=1000000 ;;
  *) limit=200000 ;;
esac

ctx_part=""
if [ -n "$transcript" ] && [ -f "$transcript" ]; then
  # Last main-chain assistant entry carrying a usage block.
  last=$(grep '"isSidechain":false' "$transcript" 2>/dev/null | grep '"usage"' | tail -1)
  if [ -n "$last" ]; then
    used=$(printf '%s' "$last" | jq -r '
      (.message.usage // .usage) as $u
      | (($u.input_tokens // 0)
         + ($u.cache_creation_input_tokens // 0)
         + ($u.cache_read_input_tokens // 0))' 2>/dev/null)
  fi
fi
[ -z "$used" ] && used=0

pct_used=$(( used * 100 / limit ))
[ "$pct_used" -gt 100 ] && pct_used=100
pct_left=$(( 100 - pct_used ))

# 10-segment gauge of remaining context.
filled=$(( pct_left / 10 ))
bar=""
for i in $(seq 1 10); do
  if [ "$i" -le "$filled" ]; then bar="${bar}${BAR_ON}"; else bar="${bar}${BAR_OFF}"; fi
done

if   [ "$pct_left" -gt 50 ]; then cc="$GREEN"
elif [ "$pct_left" -gt 20 ]; then cc="$YELLOW"
else cc="$RED"; fi

# Human-friendly used/limit (k).
used_k=$(( (used + 500) / 1000 ))
lim_k=$(( limit / 1000 ))
ctx_part=" ${SEP} ${cc}${I_CTX}${bar} ${pct_left}% free${R} ${GREY}(${used_k}k/${lim_k}k used)${R}"

# --- Diff stats ----------------------------------------------------------
diff_part=""
if [ "$added" -gt 0 ] || [ "$removed" -gt 0 ]; then
  diff_part=" ${SEP} ${GREEN}${I_ADD}${added}${R} ${RED}${I_DEL}${removed}${R}"
fi

# --- Cost + duration -----------------------------------------------------
cost_part=""
cost_fmt=$(printf '%.2f' "$cost" 2>/dev/null)
if [ "$cost_fmt" != "0.00" ]; then
  cost_part=" ${SEP} ${ORANGE}${I_COST}${cost_fmt}${R}"
fi
dur_part=""
if [ "$dur" -gt 0 ]; then
  secs=$(( dur / 1000 ))
  if [ "$secs" -ge 60 ]; then dur_disp="$(( secs / 60 ))m$(( secs % 60 ))s"; else dur_disp="${secs}s"; fi
  dur_part=" ${GREY}${I_TIME}${dur_disp}${R}"
fi

# --- Output style (only when non-default) --------------------------------
style_part=""
[ -n "$style" ] && [ "$style" != "default" ] && style_part=" ${SEP} ${MAG}${I_STYLE}${style}${R}"

# --- Session title (truncated) -------------------------------------------
title_part=""
if [ -n "$title" ]; then
  if [ ${#title} -gt 44 ]; then title="${title:0:43}…"; fi
  title_part=" ${SEP} ${B}\033[38;5;231m${I_TITLE}${title}${R}"
fi
model_part="${B}${CYAN}${I_MODEL}${model}${R}"
dir_part=" ${SEP} ${BLUE}${I_DIR}${dir_short}${R}"

# --- Width-aware assembly ------------------------------------------------
# Claude Code (v2.1.153+) exports COLUMNS. If the full line would exceed the
# terminal width it can wrap awkwardly, so we drop low-priority segments in
# order until it fits; model + context are always kept. Segment widths honor
# the active icon mode (GLYPH_WIDE / vislen), so truncation lines up.
order_names=(model title dir   git   ctx   diff   cost   dur   style)
order_parts=("$model_part" "$title_part" "$dir_part" "$git_part" "$ctx_part" "$diff_part" "$cost_part" "$dur_part" "$style_part")
drop_order=(dur cost style diff git title dir)   # first listed = dropped first
skipped=""

assemble() {
  line=""; local i n
  for i in "${!order_names[@]}"; do
    n="${order_names[$i]}"
    case " $skipped " in *" $n "*) continue ;; esac
    line+="${order_parts[$i]}"
  done
}
vislen() {  # visible (display) width of $1, ANSI stripped
  local p; p=$(printf '%b' "$1" | sed $'s/\x1b\\[[0-9;]*m//g')
  if [ "$GLYPH_WIDE" = 1 ] && command -v perl >/dev/null 2>&1; then
    # Non-Mono Nerd Font: PUA/emoji glyphs each occupy two columns.
    printf '%s' "$p" | perl -CSDA -ne '
      my $w = 0;
      for my $c (split //) {
        my $o = ord $c;
        $w += ( ($o >= 0xE000  && $o <= 0xF8FF)     # BMP Private Use Area
             || ($o >= 0xF0000)                      # supplementary PUA (MD icons)
             || ($o >= 0x1F300 && $o <= 0x1FAFF)     # emoji
             || ($o >= 0x2600  && $o <= 0x27BF) )    # misc symbols / dingbats
             ? 2 : 1;
      }
      print $w;'
  else
    printf '%s' "${#p}"
  fi
}

assemble
cols=${COLUMNS:-0}
if [ "$cols" -gt 0 ]; then
  budget=$((cols - 1))
  di=0
  while [ "$(vislen "$line")" -gt "$budget" ] && [ "$di" -lt "${#drop_order[@]}" ]; do
    skipped="$skipped ${drop_order[$di]}"; di=$((di + 1))
    assemble
  done
  # Last resort (terminal narrower than model+context): hard clip, no wrap.
  if [ "$(vislen "$line")" -gt "$budget" ]; then
    plain=$(printf '%b' "$line" | sed $'s/\x1b\\[[0-9;]*m//g')
    printf '%s\033[0m' "${plain:0:budget}"
    exit 0
  fi
fi
printf '%b' "$line"
