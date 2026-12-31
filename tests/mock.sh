#!/usr/bin/env bash
# mock.sh — Test statusline.sh with mock JSON data
#
# Usage: ./tests/mock.sh [scenario]
# Scenarios: normal, warning, danger, startup, agent, worktree, style, effort, remote, fable,
#            boot, window, primary, ascii, nerdfont

set -euo pipefail

SCRIPT="${1:-all}"
STATUSLINE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/statusline.sh"

if [[ ! -x "$STATUSLINE" ]]; then
  echo "Error: $STATUSLINE not found or not executable"
  exit 1
fi

NOW=$(date +%s)
REPO_DIR="$(dirname "$STATUSLINE")"
RESET_5H=$(( NOW + 4 * 3600 + 12 * 60 ))
RESET_7D=$(( NOW + 5 * 86400 ))

run_test() {
  local label="$1"
  local json="$2"
  local env_prefix="${3:-}"

  echo ""
  echo "━━━ $label ━━━"
  if [[ -n "$env_prefix" ]]; then
    echo "$json" | env "$env_prefix" "$STATUSLINE"
  else
    echo "$json" | "$STATUSLINE"
  fi
  echo ""
}

# The boot cost is only known if the session was first seen with an empty
# context, so a demo of it has to start a session before the priming call.
start_session() { # $1=json of any later call
  local tmp="${TMPDIR:-/tmp}"
  rm -f "${tmp%/}/claude-statusline-context-$(jq -r '.session_id' <<< "$1")"
  jq -c '.context_window |= (.used_percentage = null | .total_input_tokens = 0 | .current_usage = null)' <<< "$1" \
    | "$STATUSLINE" > /dev/null
}

run_test_primed() {
  local label="$1"
  local boot_json="$2"
  local json="$3"

  start_session "$boot_json"
  "$STATUSLINE" <<< "$boot_json" > /dev/null
  run_test "$label" "$json"
}

# Preview scenarios (the README images). Like the boot-cost demo, the boot-cost
# label only shows up on a primed session, so $3 is the boot percentage, applied
# to a fresh cache by a priming call before the shown one. $4=1 also seeds a
# dirty working tree for the directory, which the danger scenario shows
# (statusline.sh reads it back from its 15 s git cache).
run_preview() {
  local label="$1" json="$2" boot_pct="$3" dirty="${4:-0}"
  local tmp
  tmp="${TMPDIR:-/tmp}"; tmp="${tmp%/}"
  start_session "$json"
  jq -c --argjson b "$boot_pct" '.context_window |= (.used_percentage = $b | .total_input_tokens = $b * .context_window_size / 100)' <<< "$json" \
    | "$STATUSLINE" > /dev/null
  if [[ "$dirty" == "1" ]]; then
    local cwd
    cwd=$(jq -r '.workspace.current_dir' <<< "$json")
    echo "$(jq -r '.worktree.branch' <<< "$json")|*" > "$tmp/claude-statusline-git-$(cksum <<< "$cwd" | cut -d' ' -f1)"
  fi
  run_test "$label" "$json"
}

# ── Test data ──

JSON_NORMAL='{"model":{"display_name":"Opus 4.6"},"effort":{"level":"medium"},"session_id":"mock-normal","context_window":{"used_percentage":42,"total_input_tokens":420000,"current_usage":{"input_tokens":420000},"context_window_size":1000000},"cost":{"total_cost_usd":3.85,"total_lines_added":150,"total_lines_removed":30,"total_duration_ms":222000},"workspace":{"current_dir":"/Users/dev/my-project"},"worktree":{"branch":"feat/new-cache"},"rate_limits":{"five_hour":{"used_percentage":15,"resets_at":'"$RESET_5H"'},"seven_day":{"used_percentage":8,"resets_at":'"$RESET_7D"'}}}'

JSON_WARNING='{"model":{"display_name":"Sonnet 4.6"},"effort":{"level":"high"},"session_id":"mock-warning","context_window":{"used_percentage":75,"total_input_tokens":150000,"current_usage":{"input_tokens":150000},"context_window_size":200000},"cost":{"total_cost_usd":12.40,"total_lines_added":280,"total_lines_removed":45,"total_duration_ms":725000},"workspace":{"current_dir":"/Users/dev/my-project"},"worktree":{"branch":"feat/auth"},"rate_limits":{"five_hour":{"used_percentage":52,"resets_at":'"$(( NOW + 2 * 3600 ))"'}}}'

JSON_DANGER='{"model":{"display_name":"Opus 4.6"},"effort":{"level":"max"},"fast_mode":true,"session_id":"mock-danger","context_window":{"used_percentage":92,"total_input_tokens":920000,"current_usage":{"input_tokens":920000},"context_window_size":1000000},"cost":{"total_cost_usd":65.30,"total_lines_added":500,"total_lines_removed":120,"total_duration_ms":2712000},"workspace":{"current_dir":"'"$REPO_DIR"'"},"worktree":{"branch":"main"},"rate_limits":{"five_hour":{"used_percentage":93,"resets_at":'"$(( NOW + 12 * 60 ))"'},"seven_day":{"used_percentage":62,"resets_at":'"$(( NOW + 72 * 3600 ))"'}}}'

JSON_STARTUP='{"model":{"display_name":"Opus 4.6 (1M context)"},"effort":{"level":"low"},"session_id":"mock-startup","context_window":{"used_percentage":0,"total_input_tokens":0,"current_usage":null,"context_window_size":1000000},"cost":{"total_cost_usd":0,"total_duration_ms":0},"workspace":{"current_dir":"/Users/dev/my-project"}}'

JSON_AGENT='{"model":{"display_name":"Claude Opus 4.6"},"session_id":"mock-agent","context_window":{"used_percentage":42,"total_input_tokens":420000,"current_usage":{"input_tokens":420000},"context_window_size":1000000},"cost":{"total_cost_usd":0.85,"total_lines_added":150,"total_lines_removed":30,"total_duration_ms":222000},"workspace":{"current_dir":"/Users/dev/my-project"},"worktree":{"branch":"main"},"agent":{"name":"code-reviewer"}}'

# Output style: shown after the model name, hidden when it is "default".
JSON_STYLE='{"model":{"display_name":"Claude Opus 4.6"},"session_id":"mock-style","output_style":{"name":"Testing"},"context_window":{"used_percentage":42,"total_input_tokens":420000,"current_usage":{"input_tokens":420000},"context_window_size":1000000},"cost":{"total_cost_usd":0.85,"total_duration_ms":222000},"workspace":{"current_dir":"/Users/dev/my-project"}}'

# Effort level and fast mode: after the model name, before the output style.
json_effort() { # $1=level  $2=fast_mode (true|false)
  jq -c --arg l "$1" --argjson f "$2" '.session_id = "mock-effort-" + $l | .output_style = {name: "Explanatory"} | .effort = {level: $l} | .fast_mode = $f' <<< "$JSON_STYLE"
}

# Remote Control: fake sessions/<pid>.json files in a throwaway config dir.
# The "stale" file names a PID that is not running, so it must stay hidden.
RC_CONFIG="$(mktemp -d)"
trap 'rm -rf "$RC_CONFIG"' EXIT
mkdir "$RC_CONFIG/sessions"
printf '{"pid":%s,"sessionId":"rc-on","bridgeSessionId":"session_mock"}\n' "$$" > "$RC_CONFIG/sessions/on.json"
printf '{"pid":%s,"sessionId":"rc-off","bridgeSessionId":null}\n' "$$" > "$RC_CONFIG/sessions/off.json"
printf '{"pid":99999999,"sessionId":"rc-stale","bridgeSessionId":"session_mock"}\n' > "$RC_CONFIG/sessions/stale.json"

run_remote() {
  local s
  for s in on off stale; do
    run_test "Remote Control $s" "$(jq -c --arg s "rc-$s" '.session_id = $s' <<< "$JSON_STYLE")" "CLAUDE_CONFIG_DIR=$RC_CONFIG"
  done
}

# Fable has its own weekly quota, so the overall 7-day bar shows only "?" for it
# (plus the reset countdown) unless the overall limit is nearly gone (5% remaining or less), as in the second.
JSON_FABLE='{"model":{"id":"claude-fable-5-1","display_name":"Fable 5.1"},"session_id":"mock-fable","context_window":{"used_percentage":42,"total_input_tokens":420000,"current_usage":{"input_tokens":420000},"context_window_size":1000000},"cost":{"total_cost_usd":3.85,"total_duration_ms":222000},"workspace":{"current_dir":"/Users/dev/my-project"},"rate_limits":{"five_hour":{"used_percentage":15,"resets_at":'"$RESET_5H"'},"seven_day":{"used_percentage":8,"resets_at":'"$RESET_7D"'}}}'
JSON_FABLE_LOW='{"model":{"id":"claude-fable-5-1","display_name":"Fable 5.1"},"session_id":"mock-fable-low","context_window":{"used_percentage":42,"total_input_tokens":420000,"current_usage":{"input_tokens":420000},"context_window_size":1000000},"cost":{"total_cost_usd":3.85,"total_duration_ms":222000},"workspace":{"current_dir":"/Users/dev/my-project"},"rate_limits":{"five_hour":{"used_percentage":15,"resets_at":'"$RESET_5H"'},"seven_day":{"used_percentage":95,"resets_at":'"$RESET_7D"'}}}'

JSON_WORKTREE='{"model":{"display_name":"Claude Opus 4.6"},"session_id":"mock-worktree","context_window":{"used_percentage":42,"total_input_tokens":420000,"current_usage":{"input_tokens":420000},"context_window_size":1000000},"cost":{"total_cost_usd":0.85,"total_lines_added":150,"total_lines_removed":30,"total_duration_ms":222000},"workspace":{"current_dir":"/Users/dev/my-project"},"worktree":{"branch":"worktree-my-feature","name":"my-feature","path":"/path/to/worktree"}}'

# Boot cost: the priming call reports a low percentage (startup config only),
# the real call reports a much higher one -- the gap between them is what the
# dark-grey "boot" zone on the bar represents.
JSON_BOOT_PRIME='{"model":{"display_name":"Claude Opus 4.6"},"session_id":"mock-boot","context_window":{"used_percentage":18,"total_input_tokens":180000,"current_usage":{"input_tokens":180000},"context_window_size":1000000},"cost":{"total_cost_usd":0,"total_duration_ms":0},"workspace":{"current_dir":"/Users/dev/my-project"},"worktree":{"branch":"main"}}'
JSON_BOOT='{"model":{"display_name":"Claude Opus 4.6"},"session_id":"mock-boot","context_window":{"used_percentage":48,"total_input_tokens":480000,"current_usage":{"input_tokens":480000},"context_window_size":1000000},"cost":{"total_cost_usd":1.10,"total_lines_added":40,"total_lines_removed":5,"total_duration_ms":95000},"workspace":{"current_dir":"/Users/dev/my-project"},"worktree":{"branch":"main"}}'

# Auto-compact window: the label is derived from the tokens and the percentage.
# All steps share a session, so the 50k boot cost must survive window changes.
json_window() { # $1=used_percentage  $2=total_input_tokens
  jq -c --argjson p "$1" --argjson t "$2" '.session_id = "mock-window" | .model.id = "claude-opus-4-6" | .context_window |= (.used_percentage = $p | .total_input_tokens = $t)' <<< "$JSON_STYLE"
}

run_window() {
  local config="CLAUDE_CONFIG_DIR=$RC_CONFIG"
  start_session "$(json_window 0 0)"
  printf '{"modelSettings":{"claude-opus-4-6":{"autoCompactWindow":520000}}}\n' > "$RC_CONFIG/settings.json"
  run_test "Auto-compact window: default 400k (13%, all boot)" "$(json_window 13 50000)" "$config"
  run_test "Auto-compact window: default 400k (56%)" "$(json_window 56 223175)" "$config"
  run_test "Auto-compact window: user setting 520k (43%)" "$(json_window 43 223175)" "$config"
  run_test "Auto-compact window: unknown, 435k with error band (51%)" "$(json_window 51 222870)" "$config"
  run_test "Auto-compact window: full 1M (22%)" "$(json_window 22 223175)" "$config"
  rm "$RC_CONFIG/settings.json"
}

run_boot() {
  local tmp="${TMPDIR:-/tmp}"
  run_test_primed "Boot cost indicator (18% boot, 48% chat)" "$JSON_BOOT_PRIME" "$JSON_BOOT"
  rm -f "${tmp%/}/claude-statusline-context-mock-boot"
  run_test "Boot cost unknown (reopened session, cache lost)" "$JSON_BOOT"
}

# Primary branch: master/main/stable/trunk gets a yellow name and a warning
# glyph, since working directly on one is usually a mistake worth noticing.
JSON_PRIMARY='{"model":{"display_name":"Claude Opus 4.6"},"session_id":"mock-primary","context_window":{"used_percentage":20,"total_input_tokens":200000,"current_usage":{"input_tokens":200000},"context_window_size":1000000},"cost":{"total_cost_usd":0.40,"total_lines_added":12,"total_lines_removed":2,"total_duration_ms":60000},"workspace":{"current_dir":"/Users/dev/my-project"},"worktree":{"branch":"master"}}'

# ── Run tests ──

case "${SCRIPT}" in
  normal)   run_preview "Normal (42%, 12% boot)" "$JSON_NORMAL" 12 ;;
  warning)  run_preview "Warning (75%, 15% boot)" "$JSON_WARNING" 15 ;;
  danger)   run_preview "Danger (92%, 25% boot, dirty main)" "$JSON_DANGER" 25 1 ;;
  startup)  run_test "Session startup (zero values hidden)" "$JSON_STARTUP" ;;
  agent)    run_test "Agent mode (code-reviewer)" "$JSON_AGENT" ;;
  worktree) run_test "Worktree mode (my-feature)" "$JSON_WORKTREE" ;;
  fable)    run_test "Fable (7d shows ?)" "$JSON_FABLE"; run_test "Fable (7d shown, 5% left)" "$JSON_FABLE_LOW" ;;
  style)    run_test "Output style (Testing)" "$JSON_STYLE" ;;
  effort)   for l in low medium high xhigh max; do run_test "Effort $l" "$(json_effort $l false)"; done
            run_test "Effort high + fast" "$(json_effort high true)" ;;
  remote)   run_remote ;;
  boot)     run_boot ;;
  window)   run_window ;;
  primary)  run_test "Primary branch warning (master)" "$JSON_PRIMARY" ;;
  ascii)    run_test "ASCII fallback" "$JSON_NORMAL" "CLAUDE_STATUSLINE_ASCII=1" ;;
  nerdfont) run_test "Nerd Font mode" "$JSON_NORMAL" "CLAUDE_STATUSLINE_NERDFONT=1" ;;
  all)
    run_preview "Normal (42%, 12% boot)" "$JSON_NORMAL" 12
    run_preview "Warning (75%, 15% boot)" "$JSON_WARNING" 15
    run_preview "Danger (92%, 25% boot, dirty main)" "$JSON_DANGER" 25 1
    run_test "Session startup (zero values hidden)" "$JSON_STARTUP"
    run_test "Agent mode (code-reviewer)" "$JSON_AGENT"
    run_test "Worktree mode (my-feature)" "$JSON_WORKTREE"
    run_test "Output style (Testing)" "$JSON_STYLE"
    for l in low medium high xhigh max; do run_test "Effort $l" "$(json_effort $l false)"; done
    run_test "Effort high + fast" "$(json_effort high true)"
    run_remote
    run_test "Fable (7d shows ?)" "$JSON_FABLE"
    run_test "Fable (7d shown, 5% left)" "$JSON_FABLE_LOW"
    run_boot
    run_window
    run_test "Primary branch warning (master)" "$JSON_PRIMARY"
    run_test "ASCII fallback" "$JSON_NORMAL" "CLAUDE_STATUSLINE_ASCII=1"
    run_test "Nerd Font mode" "$JSON_NORMAL" "CLAUDE_STATUSLINE_NERDFONT=1"
    ;;
  *)
    echo "Unknown scenario: $SCRIPT"
    echo "Available: normal, warning, danger, startup, agent, worktree, style, effort, remote, fable, boot, window, primary, ascii, nerdfont, all"
    exit 1
    ;;
esac
