#!/usr/bin/env bash
# Super+Shift+R: reload Hyprland, then reload bloodshell or start it if it is
# not running.
set -u
state="${XDG_STATE_HOME:-$HOME/.local/state}/tanjun"
mkdir -p "$state"
log="$state/reload.log"
data="${XDG_DATA_HOME:-$HOME/.local/share}/tanjun-desktop"

{
  echo "=== $(date -Iseconds) ==="
  hyprctl reload >/dev/null 2>&1 || true
  if ! command -v bloodshell >/dev/null; then
    echo "bloodshell not on PATH"
    exit 1
  fi
  if bloodshell ipc call tanjun ping >/dev/null 2>&1; then
    bloodshell reload
  else
    echo "starting bloodshell from $data"
    exec bloodshell run "$data" >>"$state/shell.log" 2>&1
  fi
} >>"$log" 2>&1
