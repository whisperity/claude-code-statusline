#!/usr/bin/env bash
# shellcheck disable=SC2154
# SC2154: to_int() assigns its target variable indirectly via `printf -v`, and
# \shellcheck can't trace the name back to any call site and flags every usage
# as "<> referenced but not assigned".
#
# ~/.claude/statusline.sh — Claude Code session status line (aesthetic edition)
#
# Response output between one-line and two-line versions.
# One-line if the terminal is wide enough to fit everything, otherwise two-line.
# On narrow terminals, the "rate limits" section moves to the front of line 2 to
# balance the consumed space.
#
#   Line 1: ◆ model │ clock │ gradient progress bar percentage │ cost │ time │ rate limits | ⎇branch* │ +added/-removed │ directory
# or
#   Line 1: ◆ model │ clock │ gradient progress bar percentage │ cost │ time │ rate limits
#   Line 2: ⎇branch* │ +added/-removed │ directory
# or
#   Line 1: ◆ model │ clock │ gradient progress bar percentage │ cost │ time
#   Line 2: rate limits │ ⎇branch* │ +added/-removed │ directory
#
# Environment variables:
#
#   CLAUDE_STATUSLINE_ASCII=1     fall back to plain ASCII
#   CLAUDE_STATUSLINE_NERDFONT=1  enable Nerd Font icons
#   CLAUDE_STATUSLINE_POWERLINE=1 enable Powerline separators (defaults to NERDFONT)
#   COLORTERM=truecolor|24bit     set automatically by the system, enables truecolor gradients

set -euo pipefail

# ═══════════════════════════════════════════════════════════════
# Environment detection
# ═══════════════════════════════════════════════════════════════

USE_ASCII="${CLAUDE_STATUSLINE_ASCII:-0}"
USE_NERDFONT="${CLAUDE_STATUSLINE_NERDFONT:-0}"
USE_POWERLINE="${CLAUDE_STATUSLINE_POWERLINE:-$USE_NERDFONT}"
USE_TRUECOLOR=0
if [[ "${COLORTERM:-}" == "truecolor" || "${COLORTERM:-}" == "24bit" ]]; then
  USE_TRUECOLOR=1
fi

STATUSLINE_TMPDIR="${TMPDIR:-/tmp}"
STATUSLINE_TMPDIR="${STATUSLINE_TMPDIR%/}"
CONTEXT_CACHE_MAX_AGE=15 # sec.
GIT_CACHE_MAX_AGE=15 # sec.
FIVE_HOUR_GREY_THRESHOLD_MIN=$(( 3 * 60 ))
SEVEN_DAY_GREY_THRESHOLD_MIN=$(( 72 * 60 ))
FIVE_HOUR_GREEN_FLOOR_MIN=20
SEVEN_DAY_GREEN_FLOOR_MIN=$(( 2 * 60 ))

# ═══════════════════════════════════════════════════════════════
# Colors and symbols
# ═══════════════════════════════════════════════════════════════

# Real ESC bytes via ANSI-C quoting, not the literal text "\033" -- these are
# rendered with printf '%s', not '%b', so a value that merely *contains* the
# ASCII text "\033[...m" (e.g., a maliciously named cwd) can't forge a colour
# code. See sanitise() below for the other half of that defense.
CSI=$'\033['
RST="${CSI}0m"
BLACK="${CSI}30m"
CYAN="${CSI}36m"
BLUE="${CSI}34m"
GRAY="${CSI}90m"
DIM="${CSI}2m"
YELLOW="${CSI}33m"
GREEN="${CSI}32m"
RED="${CSI}31m"
MAGENTA="${CSI}35m"

# Anthropic brand purple (#7266EA)
if (( USE_TRUECOLOR )); then
  PURPLE="${CSI}38;2;114;102;234m"
else
  PURPLE="${CSI}35m"
fi

if (( USE_TRUECOLOR )); then
  CTX_CACHE_ZONE_COLOR="${CSI}38;2;80;80;80m"
  EMPTY_ZONE_COLOR="${CSI}38;2;60;60;60m"
else
  CTX_CACHE_ZONE_COLOR="$BLACK"
  EMPTY_ZONE_COLOR="$GRAY"
fi

# Gradient colors (truecolor): green → yellow → orange → red
GRAD_R=(46 116 186 241 239 236 233 231 211 192)
GRAD_G=(204 195 186 196 161 126 101 76 66 57)
GRAD_B=(113 89 64 15 24 34 44 60 50 43)

# No ANSI orange: take the gradient's orange stop, or bright red without truecolor.
if (( USE_TRUECOLOR )); then
  ORANGE="${CSI}38;2;${GRAD_R[5]};${GRAD_G[5]};${GRAD_B[5]}m"
else
  ORANGE="${CSI}91m"
fi

# Symbol sets
S_BAND=$'\xc2\xb1' # U+00B1 PLUS-MINUS SIGN
if [[ "$USE_ASCII" == "1" ]]; then
  S_BRAND="<>"
  S_BRANCH=">"
  S_WARN="!"
  S_TIME="@ "
  S_COST=$'$ '
  S_DIRTY="*"
  S_LIMIT="# "
  S_AGENT="@ "
  S_WORKTREE=""
  S_FAST=">>"
  S_RC="R"
  S_BAND="+/-"
  SEP=" | "
elif [[ "$USE_NERDFONT" == "1" ]]; then
  S_BRAND=$' '
  S_BRANCH=$' '
  S_WARN=" 󰀦"
  S_TIME=" "
  S_COST=$' '
  S_DIRTY=" "
  S_LIMIT="󰔟 "
  S_AGENT="⚙ "
  S_WORKTREE="  "
  # U+F0E7 nf-fa-bolt, built from bytes.
  # Bash 3.2 has no \u.
  S_FAST=$'\xef\x83\xa7'
  S_RC="⇄"
  if [[ "$USE_POWERLINE" == "1" ]]; then
    SEP=$'  '
  else
    SEP=" │ "
  fi
else
  S_BRAND="◆"
  S_WARN=" ⚠"
  S_TIME="⏲ "
  S_COST=$'$ '
  S_DIRTY="Δ"
  S_LIMIT="⟲ "
  S_AGENT="⚙ "
  S_FAST="»"
  S_RC="⇄"
  if [[ "$USE_POWERLINE" == "1" ]]; then
    # U+E0A0 is a Powerline glyph, so it is available whenever Powerline
    # separators are. It is monospace, so it occupies exactly one cell.
    S_BRANCH=$' '
    SEP="  "
  else
    # U+2387 is absent from common monospace fonts (Hack, Noto Sans Mono,
    # DejaVu Sans Mono), so fontconfig falls back to a proportional face.
    # Its East_Asian_Width is Neutral, so the terminal reserves a single
    # cell, but the proportional glyph is drawn wider than that and
    # bleeds into the next cell — which held the first letter of the
    # branch name, since this was the only tier without a trailing
    # space. The space absorbs the overflow.
    S_BRANCH="⎇ "
    SEP=" │ "
  fi
  S_WORKTREE="$S_BRANCH"
fi

# ═══════════════════════════════════════════════════════════════
# Fallback output
# ═══════════════════════════════════════════════════════════════

fallback_prompt() {
  printf '%s' "${RED}${1:-─}${RST}"
  exit 0
}

# Claude Code discards stderr, so keep it in a per-process file to quote Bash's
# own complaint (e.g., "line 42: x: unbound variable") in the marker.
ERR_LOG="${STATUSLINE_TMPDIR}/claude-statusline-err-$$"
if ( : > "$ERR_LOG" ) 2>/dev/null; then exec 2> "$ERR_LOG"; else ERR_LOG=/dev/null; fi

# Last stderr line without the "<script>: " prefix, safe to print: it can echo
# untrusted values (paths, JSON fields), so strip C0 controls.
last_error() {
  local msg
  msg=$(tail -n 1 "$ERR_LOG" 2>/dev/null) || msg=""
  if [[ "$msg" == *": line "* ]]; then msg="line ${msg#*: line }"; fi
  printf '%s' "${msg:0:100}" | LC_ALL=C tr -d '\000-\037\177'
}

# Most errors (a failing command) reach the ERR trap; fatal ones (e.g. an
# unbound variable under `set -u`) bypass it and are caught on EXIT instead.
trap 'msg=$(last_error); fallback_prompt "─ statusline failed on line $LINENO: ${msg:-$BASH_COMMAND} —"' ERR
on_exit() {
  local rc=$? msg
  if (( rc != 0 )); then msg=$(last_error); fi
  [[ "$ERR_LOG" == /dev/null ]] || rm -f "$ERR_LOG"
  if (( rc != 0 )); then
    printf '%s' "${RED}─ statusline failed: ${msg:-exit $rc} —${RST}"
    exit 0
  fi
}
trap on_exit EXIT

command -v jq &>/dev/null || fallback_prompt "─ │ jq not found"

# ═══════════════════════════════════════════════════════════════
# Utility functions
# ═══════════════════════════════════════════════════════════════

# Safe and both Darwin (BSD) and Linux (GNU) compatible modification time of
# a file.
file_mtime() {
  local file="$1" mtime=""
  if mtime=$(stat -c %Y "$file" 2>/dev/null) && [[ "$mtime" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "$mtime"
  elif mtime=$(stat -f %m "$file" 2>/dev/null) && [[ "$mtime" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "$mtime"
  else
    printf '0\n'
  fi
}

# Integer part of a value. Anything non-numeric (null, stray command
# output) becomes 0, so it can never blow up an arithmetic context and
# abort the script under `set -u`.
to_int() { # $1=raw value  $2=target variable name
  local raw="$1" v
  if [[ "$raw" == *[eE]* ]]; then
    v=$(LC_ALL=C printf '%.10f' "$raw" 2>/dev/null)
    v="${v%%.*}"
  else
    v="${raw%%.*}"
  fi
  [[ "$v" =~ ^-?[0-9]+$ ]] || v=0
  printf -v "$2" '%s' "$v"
}

# Strip C0 control characters and DEL from a value that reaches the
# terminal. A directory name may legally contain a raw ESC, which would
# otherwise be emitted verbatim and run as a terminal control sequence.
# The range stops at \x7f on purpose: 0x80-0x9f are UTF-8 continuation
# bytes, not C1 controls, and stripping them would corrupt non-ASCII names.
sanitise() { # $1=target variable name, holding the value to clean in place
  local v="${!1}"
  printf -v "$1" '%s' "${v//[$'\x01'-$'\x1f'$'\x7f']/}"
}

# ═══════════════════════════════════════════════════════════════
# Read JSON (single jq pass)
# ═══════════════════════════════════════════════════════════════

input=$(cat)

parsed=$(echo "$input" | jq -r '
  (.model.display_name // ""),
  (.output_style.name // ""),
  (.effort.level // ""),
  (.fast_mode // false | tostring),
  (.session_id // ""),
  (.context_window.used_percentage // 0 | tostring),
  (if .context_window.current_usage == null then 0 else .context_window.total_input_tokens // 0 end | tostring),
  (.context_window.context_window_size // 0 | tostring),
  (.cost.total_cost_usd // 0 | (. * 100 | round) / 100 | tostring),
  (.cost.total_duration_ms // 0 | tostring),
  (.workspace.current_dir // "."),
  (.worktree.branch // ""),
  (.cost.total_lines_added // 0 | tostring),
  (.cost.total_lines_removed // 0 | tostring),
  (.rate_limits.five_hour.used_percentage // -1 | tostring),
  (.rate_limits.five_hour.resets_at // -1 | tostring),
  (.rate_limits.seven_day.used_percentage // -1 | tostring),
  (.rate_limits.seven_day.resets_at // -1 | tostring),
  (.model.id // ""),
  (.workspace.current_dir // "." | split("/") | last),
  (.worktree.name // ""),
  (.agent.name // ""),
  "END"
' 2>/dev/null) || fallback_prompt "─ │ parse error"

{
  IFS= read -r model_name
  IFS= read -r style_name
  IFS= read -r effort_level
  IFS= read -r fast_mode
  IFS= read -r session_id
  IFS= read -r ctx_pct
  IFS= read -r ctx_tokens
  IFS= read -r ctx_size
  IFS= read -r cost
  IFS= read -r duration_ms
  IFS= read -r cwd_full
  IFS= read -r branch
  IFS= read -r lines_add
  IFS= read -r lines_rm
  IFS= read -r rate5h
  IFS= read -r reset5h
  IFS= read -r rate7d
  IFS= read -r reset7d
  IFS= read -r model_id
  IFS= read -r dir
  IFS= read -r wt_name
  IFS= read -r agent_name
  IFS= read -r _sentinel
} <<< "$parsed"

# Every field below is attacker-controllable (a directory name, a branch, a
# subagent name, ...) and ends up in the final output, so strip C0 controls
# from each before it's used for anything -- comparisons, cache keys, or
# display -- rather than trying to catch every render site individually.
for _f in model_name style_name cwd_full branch dir wt_name agent_name; do
  sanitise "$_f"
done

# ═══════════════════════════════════════════════════════════════
# Model
# ═══════════════════════════════════════════════════════════════

model="${model_name:-─}"

# Remote Control: the payload has no field for it.
# Its `remote` object only appears when this TUI is attached to a remote session as a viewer.
# Claude Code records the bridge in <config dir>/sessions/<pid>.json instead.
# bridgeSessionId is a "session_..." string while connected, and null after.
# A file left behind by a dead process does not count.
rc_section=""
rc_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/sessions"
if [[ -n "$session_id" && -d "$rc_dir" ]]; then
  rc_pids=$(jq -r --arg sid "$session_id" '
    select(.sessionId == $sid and (.bridgeSessionId | type) == "string" and .bridgeSessionId != "")
    | .pid
  ' "$rc_dir"/*.json 2>/dev/null) || rc_pids=""
  for rc_pid in $rc_pids; do
    if [[ "$rc_pid" =~ ^[0-9]+$ ]] && kill -0 "$rc_pid" 2>/dev/null; then
      rc_section="${MAGENTA}${S_RC}${RST}"
      break
    fi
  done
fi

style_label=""
# First 4 characters are enough to tell styles apart.
if [[ -n "$style_name" && "$style_name" != "default" ]]; then style_label=" ${style_name:0:4}"; fi

# Effort: one bar glyph, coloured from calm to hot.
# ASCII has no bar, so the level is spelled with letters.
# An absent or unknown level (the model has no effort parameter) shows nothing.
# $ei indexes the truecolor gradient.
effort_label=""
case "$effort_level" in
  low)    ei=0; e_ascii="L";  e_ansi="$BLUE" ;;
  medium) ei=3; e_ascii="M";  e_ansi="$GREEN" ;;
  high)   ei=5; e_ascii="H";  e_ansi="$YELLOW" ;;
  xhigh)  ei=7; e_ascii="!";  e_ansi="$MAGENTA" ;;
  max)    ei=9; e_ascii="!!"; e_ansi="$RED" ;;
  *)      ei=-1 ;;
esac
if (( ei >= 0 )); then
  if [[ "$USE_ASCII" == "1" ]]; then e_glyph="$e_ascii"; else e_glyph="█"; fi
  if (( USE_TRUECOLOR )); then
    e_color="${CSI}38;2;${GRAD_R[$ei]};${GRAD_G[$ei]};${GRAD_B[$ei]}m"
  else
    e_color="$e_ansi"
  fi
  effort_label="${e_color}${e_glyph}${RST}"
fi
if [[ "$fast_mode" == "true" ]]; then effort_label+="${YELLOW}${S_FAST}${RST}"; fi
if [[ -n "$effort_label" ]]; then effort_label=" ${effort_label}"; fi

# ═══════════════════════════════════════════════════════════════
# Context window
# ═══════════════════════════════════════════════════════════════

to_int "${ctx_pct:-0}" pct_int
if (( pct_int < 0 )); then pct_int=0; fi
if (( pct_int > 100 )); then pct_int=100; fi
to_int "${ctx_tokens:-0}" ctx_tokens
to_int "${ctx_size:-0}" ctx_size_int

# `used_percentage` is relative to the auto-compact window, which the payload
# does not contain: `context_window_size` is always the model's full window.
# Derive it from the token count instead.
# The percentage is a rounded integer, so it only pins the window down to a
# range, which narrows as the context fills up. A known window is shown as-is
# if it is in that range, or near its midpoint. In order: the user's setting,
# the model's full window, the default auto-compact window. If none matches,
# show the midpoint with an error band that covers the range.
# 0 = unknown: nothing is in the context yet.
# @see https://code.claude.com/docs/en/statusline#context-window-fields
DEFAULT_AUTO_COMPACT_WINDOW=400000
WINDOW_TOLERANCE=5000
WINDOW_ROUNDING=5000

ctx_window=0
ctx_window_band=0
if (( ctx_tokens > 0 && pct_int > 0 )); then
  window_min=$(( ctx_tokens * 200 / (2 * pct_int + 1) ))
  window_max=$(( ctx_tokens * 200 / (2 * pct_int - 1) ))
  window_mid=$(( (window_min + window_max) / 2 ))

  # "/autocompact" saves per model, under the ID without a date or "[1m]".
  # "auto" is not a number, and leaves this at 0.
  user_window=$(jq -r --arg id "$model_id" '
    ($id | sub("\\[1m\\]$"; "") | sub("-[0-9]{8}$"; "")) as $model
    | .modelSettings[$model].autoCompactWindow // .autoCompactWindow // 0
  ' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" 2>/dev/null) || user_window=0
  to_int "${user_window:-0}" user_window
  # Claude Code caps the setting at the model's full window.
  if (( user_window > ctx_size_int )); then user_window=$ctx_size_int; fi

  for known in "$user_window" "$ctx_size_int" "$DEFAULT_AUTO_COMPACT_WINDOW"; do
    if (( known > 0 )) \
        && (( ( window_min <= known && known <= window_max ) \
           || ( window_mid - known < WINDOW_TOLERANCE && known - window_mid < WINDOW_TOLERANCE ) )); then
      ctx_window=$known
      break
    fi
  done

  if (( ctx_window == 0 )); then
    ctx_window=$(( (window_mid + WINDOW_ROUNDING / 2) / WINDOW_ROUNDING * WINDOW_ROUNDING ))
    ctx_window_band=$(( window_max - ctx_window ))
    if (( ctx_window - window_min > ctx_window_band )); then ctx_window_band=$(( ctx_window - window_min )); fi
  fi
fi

# ═══════════════════════════════════════════════════════════════
# Context cache snapshot
# ═══════════════════════════════════════════════════════════════

CONTEXT_CACHE="${STATUSLINE_TMPDIR}/claude-statusline-context-${session_id:-default}"

# Snapshot the pre-chat context cost on first execution, and re-arm it
# after a "/compact". The cache holds tokens, not percentages, because the
# auto-compact window can change mid-session ("/autocompact", "/model").
# Two independent signals detect compaction, either is sufficient:
#
#   1. Definitive: `context_window.current_usage` is null (or all zeros)
#      before the first API response in the session, and again immediately
#      after "/compact" until the next API call repopulates it (per Claude
#      Code docs) — so `ctx_tokens` falling to 0 means a compaction
#      happened. The fresh usage isn't known yet, so the snapshot is
#      invalidated and left pending until the next API call.
#   2. Heuristic fallback, in case a compaction is missed by signal 1
#      (e.g., the statusline didn't run during that exact window):
#      `ctx_tokens` at least 25% below the highest value observed so far
#      also means a compaction happened. Smaller dips occur without one.
#      Here the fresh usage is known immediately — no pending step.
#
# ctx_cache_state:
#   0 = pre-first-API-call
#   1 = pending: awaiting repopulation after a signal-1 (definitive) detection
#   2 = valid: (re)armed via the initial snapshot or a signal-1 detection
#   3 = valid: (re)armed via a signal-2 (heuristic) detection
ctx_cache_tokens=0
ctx_cache_state=0
ctx_cache_last=0

context_cache_is_stale() {
  [[ ! -f "$CONTEXT_CACHE" ]] && return 0
  local cache_age=$(( $(date +%s) - $(file_mtime "$CONTEXT_CACHE") ))
  (( cache_age > CONTEXT_CACHE_MAX_AGE ))
}

write_context_cache() {
  printf '%s\n%s\n%s\n' "$ctx_cache_tokens" "$ctx_cache_state" "$ctx_cache_last" > "$CONTEXT_CACHE"
}

snapshot_context() { # $1=new ctx_cache_state
  ctx_cache_tokens=$ctx_tokens
  ctx_cache_state=$1
  ctx_cache_last=$ctx_tokens
  write_context_cache
}

if [[ ! -f "$CONTEXT_CACHE" ]]; then
  snapshot_context $(( ctx_tokens > 0 ? 2 : 0 ))
else
  {
    IFS= read -r ctx_cache_tokens
    IFS= read -r ctx_cache_state
    IFS= read -r ctx_cache_last
  } < "$CONTEXT_CACHE"
  to_int "${ctx_cache_tokens:-0}" ctx_cache_tokens
  to_int "${ctx_cache_state:-0}" ctx_cache_state
  to_int "${ctx_cache_last:-0}" ctx_cache_last

  if (( ctx_cache_state == 0 || ctx_cache_state == 1 )); then
    # Initial snapshot, or repopulation after a signal-1 (definitive)
    # detection: snapshot now.
    if (( ctx_tokens > 0 )); then snapshot_context 2; fi
  elif (( ctx_tokens == 0 )); then
    # Signal 1: definitive compaction.
    snapshot_context 1
  elif (( ctx_tokens * 4 <= ctx_cache_last * 3 )); then
    # Signal 2: heuristic compaction.
    snapshot_context 3
  elif (( ctx_tokens > ctx_cache_last )); then
    # Steady growth: track the high-water mark for the next comparison.
    if context_cache_is_stale; then
      ctx_cache_last=$ctx_tokens
      write_context_cache
    fi
  fi
fi

ctx_cache_pct=0
if (( ctx_window > 0 )); then
  ctx_cache_pct=$(( (ctx_cache_tokens * 100 + ctx_window / 2) / ctx_window ))
  if (( ctx_cache_pct > pct_int )); then ctx_cache_pct=$pct_int; fi
fi

# ═══════════════════════════════════════════════════════════════
# Context progress bar (cache zone + chat zone)
# ═══════════════════════════════════════════════════════════════

# A lit cell means a whole 10% consumed, so there is no minimum of one cell.
# The boot zone is the boot percentage rounded to the nearest 10% (ties up),
# except that a rounded-up (shared) cell goes to the chat once chat usage has
# closed out that 10% interval.
bar_filled=$(( pct_int / 10 ))
if (( bar_filled > 10 )); then bar_filled=10; fi

ctx_cache_filled=$(( ctx_cache_pct / 10 ))
if (( ctx_cache_pct % 10 >= 5 && ctx_cache_filled >= bar_filled )); then
  ctx_cache_filled=$(( ctx_cache_filled + 1 ))
fi
if (( ctx_cache_filled > 10 )); then ctx_cache_filled=10; fi

# Bar has three zones: cache (dark, solid) → chat (gradient) → empty (dim)
bar=""
if [[ "$USE_ASCII" == "1" ]]; then
  for (( i=0; i<10; i++ )); do
    if (( i < ctx_cache_filled )); then bar+="="
    elif (( i < bar_filled )); then bar+="#"
    else bar+="-"; fi
  done
elif (( USE_TRUECOLOR )); then
  for (( i=0; i<10; i++ )); do
    if (( i < ctx_cache_filled )); then
      # Cache zone: dark gray solid — already consumed, can't get it back
      bar+="${CTX_CACHE_ZONE_COLOR}█"
    elif (( i < bar_filled )); then
      # Chat zone: original gradient color
      bar+="${CSI}38;2;${GRAD_R[$i]};${GRAD_G[$i]};${GRAD_B[$i]}m█"
    else
      # Empty zone: dark gray hollow
      bar+="${EMPTY_ZONE_COLOR}░"
    fi
  done
  bar+="${RST}"
else
  # ANSI fallback: pick color from overall percentage
  if (( pct_int >= 90 )); then bar_color="$RED"
  elif (( pct_int >= 70 )); then bar_color="$YELLOW"
  else bar_color="$GREEN"; fi

  for (( i=0; i<10; i++ )); do
    if (( i < ctx_cache_filled )); then bar+="${CTX_CACHE_ZONE_COLOR}█${RST}"
    elif (( i < bar_filled )); then bar+="${bar_color}█${RST}"
    else bar+="${EMPTY_ZONE_COLOR}░${RST}"; fi
  done
fi

# Cache label: pre-chat context percentage shown to the left of the
# bar, omitted below 10%.
ctx_cache_label=""
if (( ctx_cache_pct >= 10 )); then
  if (( ctx_cache_pct >= 25 )); then ctx_cache_color="$RED"
  elif (( ctx_cache_pct >= 20 )); then ctx_cache_color="$ORANGE"
  elif (( ctx_cache_pct >= 15 )); then ctx_cache_color="$YELLOW"
  else ctx_cache_color="$GRAY"; fi
  ctx_cache_label="${ctx_cache_color}${ctx_cache_pct}%${RST} "
fi

# Percentage text color (matches the bar's overall color)
# Truecolor: the text takes the colour of the bar's last filled cell, so the two
# always agree. ANSI: same 70/90 thresholds as the bar.
if (( USE_TRUECOLOR )); then
  gi=$(( bar_filled > 0 ? bar_filled - 1 : 0 ))
  pct_color="${CSI}38;2;${GRAD_R[$gi]};${GRAD_G[$gi]};${GRAD_B[$gi]}m"
elif (( pct_int >= 90 )); then pct_color="$RED"
elif (( pct_int >= 70 )); then pct_color="$YELLOW"
else pct_color="$GREEN"; fi

# Warning symbol
ctx_warn=""
if (( pct_int >= 90 )); then ctx_warn="${RED}${S_WARN}${RST}"; fi

# The window that the percentage is relative to. The full window is not
# repeated if the model's display_name already mentions it.
ctx_label=""
if (( ctx_window > 0 )) \
    && [[ "$ctx_window" != "$ctx_size_int" || "$model" != *[Cc]ontext* ]]; then
  if (( ctx_window % 1000000 == 0 )); then ctx_label="$(( ctx_window / 1000000 ))M"
  else ctx_label="$(( ctx_window / 1000 ))k"; fi
  if (( ctx_window_band > 0 )); then ctx_label+=" (${S_BAND}$(( (ctx_window_band + 999) / 1000 ))k)"; fi
  ctx_label=" ${GRAY}${ctx_label}${RST}"
fi

# ═══════════════════════════════════════════════════════════════
# Cost
# ═══════════════════════════════════════════════════════════════

cost_val="${cost:-0}"
cost_fmt=$(LC_ALL=C printf '%.2f' "$cost_val" 2>/dev/null || echo "0.00")
to_int "$cost_val" cost_int
cost_str="${cost_fmt}"

if (( cost_int >= 50 )); then cost_color="$RED"
elif (( cost_int >= 10 )); then cost_color="$YELLOW"
elif (( cost_int >= 1 )); then cost_color="$GREEN"
else cost_color="$GRAY"; fi

# ═══════════════════════════════════════════════════════════════
# Elapsed time (smart-hidden when zero)
# ═══════════════════════════════════════════════════════════════

# Compact a duration in whole seconds into a two-tier "big small" form:
# a large unit (days/weeks/months, whichever band applies) plus an
# hours-minutes-seconds tail, e.g. "1M2d 3h50m10s" or "1w3d 4h".
# A calendar month has no fixed length without real date math, which is overkill
# for a rough session-age display, so months are approximated at 30 days.
format_duration() {
  local total=$1
  local -r SEC_MIN=60 SEC_HOUR=3600 SEC_DAY=86400 SEC_WEEK=604800 SEC_MONTH=2592000
  local big="" rem=$total
  if (( total >= SEC_MONTH )); then
    local months=$(( total / SEC_MONTH ))
    rem=$(( total % SEC_MONTH ))
    local days=$(( rem / SEC_DAY ))
    rem=$(( rem % SEC_DAY ))
    big="${months}M"
    if (( days > 0 )); then big+="${days}d"; fi
  elif (( total >= SEC_WEEK )); then
    local weeks=$(( total / SEC_WEEK ))
    rem=$(( total % SEC_WEEK ))
    local days=$(( rem / SEC_DAY ))
    rem=$(( rem % SEC_DAY ))
    big="${weeks}w"
    if (( days > 0 )); then big+="${days}d"; fi
  elif (( total >= SEC_DAY )); then
    local days=$(( total / SEC_DAY ))
    rem=$(( total % SEC_DAY ))
    big="${days}d"
  fi

  local h=$(( rem / SEC_HOUR ))
  local rem2=$(( rem % SEC_HOUR ))
  local m=$(( rem2 / SEC_MIN ))
  local s=$(( rem2 % SEC_MIN ))

  local small=""
  if (( h > 0 )); then
    small="${h}h"
    if (( m > 0 || s > 0 )); then small+="${m}m"; fi
    if (( s > 0 )); then small+="${s}s"; fi
  elif (( m > 0 )); then
    small="${m}m"
    if (( s > 0 )); then small+="${s}s"; fi
  elif (( s > 0 )); then
    small="${s}s"
  fi

  if [[ -n "$big" && -n "$small" ]]; then
    echo "${big} ${small}"
  elif [[ -n "$big" ]]; then
    echo "$big"
  elif [[ -n "$small" ]]; then
    echo "$small"
  else
    echo "0s"
  fi
}


to_int "${duration_ms:-0}" dur_ms
dur_section=""
if (( dur_ms > 0 )); then
  dur_sec=$((dur_ms / 1000))
  # Skip display if it still formats to 0s (dur_ms may be a few hundred ms early in a session)
  if (( dur_sec > 0 )); then
    dur_section="${SEP}${GRAY}${S_TIME}$(format_duration "$dur_sec")${RST}"
  fi
fi

# ═══════════════════════════════════════════════════════════════
# Git branch and dirty marker (cached)
# ═══════════════════════════════════════════════════════════════

GIT_CACHE="${STATUSLINE_TMPDIR}/claude-statusline-git-$(cksum <<< "${cwd_full:-.}" | cut -d' ' -f1)"
git_branch="${branch:-}"
dirty=""

git_cache_is_stale() {
  [[ ! -f "$GIT_CACHE" ]] && return 0
  local cache_age=$(( $(date +%s) - $(file_mtime "$GIT_CACHE") ))
  (( cache_age > GIT_CACHE_MAX_AGE ))
}

if [[ -n "${cwd_full:-}" && -d "${cwd_full:-}" ]]; then
  if git_cache_is_stale; then
    if git -C "$cwd_full" rev-parse --git-dir &>/dev/null; then
      cached_branch="${git_branch}"
      if [[ -z "$cached_branch" ]]; then
        cached_branch=$(git -C "$cwd_full" -c core.useBuiltinFSMonitor=false branch --show-current 2>/dev/null) || true
        if [[ -z "$cached_branch" ]]; then
          cached_branch=$(git -C "$cwd_full" rev-parse --short HEAD 2>/dev/null) || true
        fi
      fi
      cached_dirty=""
      if ! git -C "$cwd_full" -c core.useBuiltinFSMonitor=false diff --quiet 2>/dev/null || \
         ! git -C "$cwd_full" -c core.useBuiltinFSMonitor=false diff --cached --quiet 2>/dev/null; then
        cached_dirty="*"
      fi
      echo "${cached_branch}|${cached_dirty}" > "$GIT_CACHE" 2>/dev/null || true
    else
      echo "|" > "$GIT_CACHE" 2>/dev/null || true
    fi
  fi

  if [[ -f "$GIT_CACHE" ]]; then
    IFS='|' read -r cached_br cached_dt < "$GIT_CACHE" || true
    sanitise cached_br
    if [[ -z "$git_branch" ]]; then git_branch="${cached_br}"; fi
    dirty="${cached_dt}"
  fi
fi

# ═══════════════════════════════════════════════════════════════
# Lines added/removed (smart-hidden when zero)
# ═══════════════════════════════════════════════════════════════

to_int "${lines_add:-0}" lines_add
to_int "${lines_rm:-0}" lines_rm
lines_section=""
if (( lines_add > 0 || lines_rm > 0 )); then
  lines_section="${GREEN}+${lines_add}${RST}/${RED}-${lines_rm}${RST}"
fi

# ═══════════════════════════════════════════════════════════════
# Rate limits (shown conditionally, as remaining capacity)
# ═══════════════════════════════════════════════════════════════

reset_seconds() {
  local resets_at="$1" now="$2"
  if [[ -z "$resets_at" || "$resets_at" == "-1" ]]; then
    return
  fi
  local resets_at_int
  to_int "$resets_at" resets_at_int
  local delta=$(( resets_at_int - now ))
  if (( delta < 0 )); then delta=0; fi
  echo "$delta"
}

round_half_up() { # $1=n $2=d
  echo $(( (2*$1 + $2) / (2*$2) ))
}

format_5h_reset() {
  local delta=$1
  local floor_min=$(( delta / 60 ))
  if (( floor_min >= 100 )); then
    echo "$(round_half_up "$delta" 3600)h"
  elif (( floor_min >= 10 )); then
    local m
    m=$(round_half_up "$delta" 60)
    if (( m > 99 )); then m=99; fi
    echo "${m}m"
  else
    local m=$(( delta / 60 )) s=$(( delta % 60 ))
    if (( m > 0 )); then
      if (( s > 0 )); then echo "${m}m${s}s"; else echo "${m}m"; fi
    else
      echo "${s}s"
    fi
  fi
}

format_7d_reset() {
  local delta=$1
  local floor_min=$(( delta / 60 ))
  if (( floor_min > 4320 )); then
    echo "$(round_half_up "$delta" 86400)d"
  elif (( floor_min > 720 )); then
    echo "$(round_half_up "$delta" 3600)h"
  elif (( floor_min >= 120 )); then
    local hours_part=$(( delta / 3600 ))
    local rem_sec=$(( delta % 3600 ))
    local rem_min
    rem_min=$(round_half_up "$rem_sec" 60)
    if (( rem_min == 60 )); then
      hours_part=$(( hours_part + 1 ))
      rem_min=0
    fi
    if (( rem_min > 0 )); then
      echo "${hours_part}h${rem_min}m"
    else
      echo "${hours_part}h"
    fi
  elif (( floor_min >= 10 )); then
    local m
    m=$(round_half_up "$delta" 60)
    if (( m > 119 )); then m=119; fi
    echo "${m}m"
  else
    local m=$(( delta / 60 )) s=$(( delta % 60 ))
    if (( m > 0 )); then
      if (( s > 0 )); then echo "${m}m${s}s"; else echo "${m}m"; fi
    else
      echo "${s}s"
    fi
  fi
}

# Color for the reset countdown: grey above grey_threshold_min, green
# at or below green_floor_min (a hard cutoff, not part of the
# continuous scale), and otherwise 9 gradient stops (indices 1-9; index 0 is
# reserved for the green floor) spread to 8 equal steps across the interval:
# (green_floor_min, grey_threshold_min].
time_left_color() {
  local floor_min=$1 grey_threshold_min=$2 green_floor_min=$3
  if (( floor_min > grey_threshold_min )); then
    echo "$GRAY"
    return
  fi
  if (( floor_min <= green_floor_min )); then
    if (( USE_TRUECOLOR )); then
      printf '%s\n' "${CSI}38;2;${GRAD_R[0]};${GRAD_G[0]};${GRAD_B[0]}m"
    else
      echo "$GREEN"
    fi
    return
  fi
  local span=$(( grey_threshold_min - green_floor_min ))
  if (( USE_TRUECOLOR )); then
    local gi=$(( 1 + (floor_min - green_floor_min) * 8 / span ))
    if (( gi > 9 )); then gi=9; fi
    printf '%s\n' "${CSI}38;2;${GRAD_R[$gi]};${GRAD_G[$gi]};${GRAD_B[$gi]}m"
  else
    local frac_pct=$(( (floor_min - green_floor_min) * 100 / span ))
    if (( frac_pct > 66 )); then echo "$RED"
    elif (( frac_pct > 33 )); then echo "$YELLOW"
    else echo "$GREEN"; fi
  fi
}

remaining_pct_color() {
  local pct=$1
  if (( pct <= 10 )); then echo "$RED"
  elif (( pct <= 30 )); then echo "$YELLOW"
  else echo "$GREEN"; fi
}

rate_warn() {
  local pct=$1
  if (( pct <= 10 )); then echo "${RED}${S_WARN}${RST}"; fi
}

draw_remaining_bar() {
  local pct=$1
  local filled=$(( pct / 10 ))
  if (( filled > 10 )); then filled=10; fi
  if (( filled < 0 )); then filled=0; fi
  if (( pct > 0 && filled == 0 )); then filled=1; fi
  local b=""
  if [[ "$USE_ASCII" == "1" ]]; then
    for (( i=0; i<10; i++ )); do
      if (( i < filled )); then b+="#"; else b+="-"; fi
    done
  elif (( USE_TRUECOLOR )); then
    for (( i=0; i<10; i++ )); do
      if (( i < filled )); then
        local gi=$(( 9 - i ))
        b+="${CSI}38;2;${GRAD_R[$gi]};${GRAD_G[$gi]};${GRAD_B[$gi]}m█"
      else
        b+="${EMPTY_ZONE_COLOR}░"
      fi
    done
    b+="${RST}"
  else
    local bcolor
    bcolor=$(remaining_pct_color "$pct")
    for (( i=0; i<10; i++ )); do
      if (( i < filled )); then b+="█"; else b+="░"; fi
    done
    b="${bcolor}${b}${RST}"
  fi
  echo "$b"
}

rate_section=""
to_int "${rate5h:--1}" rate5h_int
to_int "${rate7d:--1}" rate7d_int
now_epoch=$(date +%s)

rate_parts=""
rate_limit_icon="${GRAY}${DIM}${S_LIMIT}${RST}"
if (( rate5h_int >= 0 )); then
  remaining5h=$(( 100 - rate5h_int ))
  if (( remaining5h < 0 )); then remaining5h=0; fi
  if (( remaining5h > 100 )); then remaining5h=100; fi
  bar5h=$(draw_remaining_bar "$remaining5h")
  color5h=$(remaining_pct_color "$remaining5h")
  sec5h=$(reset_seconds "$reset5h" "$now_epoch")
  if [[ -n "$sec5h" ]]; then
    label5h=$(format_5h_reset "$sec5h")
    label_color5h=$(time_left_color "$(( sec5h / 60 ))" "$FIVE_HOUR_GREY_THRESHOLD_MIN" "$FIVE_HOUR_GREEN_FLOOR_MIN")
  else
    label5h="5h"
    label_color5h="$GRAY"
  fi
  warn5h=$(rate_warn "$remaining5h")
  rate_parts+="${rate_limit_icon}${label_color5h}${label5h}:${RST} ${bar5h} ${color5h}${remaining5h}%${RST}${warn5h}"
fi
# Fable has its own weekly quota that the payload doesn't expose and that runs
# out first, so the overall 7-day bar overstates what is left.
# Show only the reset countdown and a "?", unless the overall limit itself is
# nearly gone (5% remaining or less).
unknown7d=0
if [[ "$model_id" == *fable* ]] && (( 100 - rate7d_int > 5 )); then unknown7d=1; fi
if (( rate7d_int >= 0 )); then
  remaining7d=$(( 100 - rate7d_int ))
  if (( remaining7d < 0 )); then remaining7d=0; fi
  if (( remaining7d > 100 )); then remaining7d=100; fi
  bar7d=$(draw_remaining_bar "$remaining7d")
  color7d=$(remaining_pct_color "$remaining7d")
  sec7d=$(reset_seconds "$reset7d" "$now_epoch")
  if [[ -n "$sec7d" ]]; then
    label7d=$(format_7d_reset "$sec7d")
    label_color7d=$(time_left_color "$(( sec7d / 60 ))" "$SEVEN_DAY_GREY_THRESHOLD_MIN" "$SEVEN_DAY_GREEN_FLOOR_MIN")
  else
    label7d="7d"
    label_color7d="$GRAY"
  fi
  warn7d=$(rate_warn "$remaining7d")
  if [[ -n "$rate_parts" ]]; then rate_parts+="$SEP"; fi
  if (( unknown7d )); then
    rate_parts+="${rate_limit_icon}${label_color7d}${label7d}:${RST} ${GRAY}?${RST}"
  else
    rate_parts+="${rate_limit_icon}${label_color7d}${label7d}:${RST} ${bar7d} ${color7d}${remaining7d}%${RST}${warn7d}"
  fi
fi
if [[ -n "$rate_parts" ]]; then
  rate_section="${SEP}${rate_parts}"
fi

# ═══════════════════════════════════════════════════════════════
# Assemble the output lines
# ═══════════════════════════════════════════════════════════════

# Character count of a line with its ANSI color codes (real ESC bytes, not
# the literal text "\033") stripped, i.e. how many terminal columns it
# actually occupies. Approximate: doesn't account for double-width glyphs
# (CJK, some emoji), so a line right at the edge of the terminal width may
# still wrap by a cell or two.
visible_len() {
  local stripped
  # ${CSI} is ESC followed by a literal '[', which is a regex metachar --
  # keep it escaped in the pattern so it isn't read as a bracket expression.
  stripped=$(printf '%s' "$1" | sed -E "s/${CSI:0:1}\\[[0-9;]*m//g")
  printf '%s' "${#stripped}"
}

now=$(date +%H:%M:%S)
term_cols="${COLUMNS:-0}"
to_int "$term_cols" term_cols

line1="${PURPLE}${S_BRAND}${RST}${rc_section} ${CYAN}${model}${RST}${effort_label}${style_label}"
line1+="${SEP}${CYAN}${now}${RST}"
line1+="${SEP}${ctx_cache_label}${bar} ${pct_color}${pct_int}%${RST}${ctx_warn}${ctx_label}"
line1+="${SEP}${cost_color}${S_COST}${cost_str}${RST}"
line1+="${dur_section}"

line1_wide="${line1}${rate_section}"

parts=()
if [[ -n "$git_branch" ]]; then
  dirty_display=""
  if [[ -n "$dirty" ]]; then dirty_display="${MAGENTA}${S_DIRTY% }${RST}"; fi
  branch_color="$GRAY"
  branch_warn=""
  case "$git_branch" in
    master | main | stable | trunk)
      branch_color="$YELLOW"
      branch_warn="${YELLOW} ${S_WARN# }${RST} "
      ;;
  esac
  parts+=("${branch_color}${S_BRANCH}${git_branch}${RST}${dirty_display}${branch_warn}")
fi
if [[ -n "$lines_section" ]]; then
  parts+=("${lines_section}")
fi
parts+=("${BLUE}${dir}${RST}")

# Agent / worktree indicator (only shown for non-main sessions)
if [[ -n "${wt_name:-}" ]]; then
  parts+=("${YELLOW}${S_AGENT}${S_WORKTREE}${wt_name}${RST}")
elif [[ -n "${agent_name:-}" ]]; then
  parts+=("${YELLOW}${S_AGENT}${agent_name}${RST}")
fi

line2=""
for i in "${!parts[@]}"; do
  if (( i > 0 )); then
    line2+="${SEP}"
  fi
  line2+="${parts[$i]}"
done

combined_len=$(( $(visible_len "$line1_wide") + $(visible_len "$SEP") + $(visible_len "$line2") ))

# ═══════════════════════════════════════════════════════════════
# Output
# ═══════════════════════════════════════════════════════════════

if (( term_cols > 0 && combined_len <= term_cols )); then
  printf '%s' "${line1_wide}${SEP}${line2}"
else
  line2_narrow="$line2"
  if [[ -n "$rate_parts" ]]; then
    line2_narrow="${rate_parts}${SEP}${line2}"
  fi
  printf '%s\n%s' "$line1" "$line2_narrow"
fi
