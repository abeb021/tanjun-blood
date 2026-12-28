#!/usr/bin/env bash
# Super+Shift+R: ask bloodshell to read the config again. niri reloads its own
# config when the file is saved.
set -u
state="${XDG_STATE_HOME:-$HOME/.local/state}/tanjun"
mkdir -p "$state"
log="$state/reload.log"

{
  echo "=== $(date -Iseconds) ==="
  if ! command -v bloodshell >/dev/null; then
    echo "bloodshell not on PATH"
    exit 1
  fi
  bloodshell reload
} >>"$log" 2>&1
