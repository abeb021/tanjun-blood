#!/usr/bin/env bash
# Super+Shift+R: reload Hyprland, then ask bloodshell to read the config again.
set -u
state="${XDG_STATE_HOME:-$HOME/.local/state}/tanjun"
mkdir -p "$state"
log="$state/reload.log"

{
  echo "=== $(date -Iseconds) ==="
  hyprctl reload >/dev/null 2>&1 || true
  if ! command -v bloodshell >/dev/null; then
    echo "bloodshell not on PATH"
    exit 1
  fi
  bloodshell reload
} >>"$log" 2>&1
