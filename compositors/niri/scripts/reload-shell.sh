#!/usr/bin/env bash
# Super+Shift+R: ask bloodshell to read the config again, or start it if it is
# not running. niri reloads its own config when the file is saved.
set -u
state="${XDG_STATE_HOME:-$HOME/.local/state}/tanjun"
mkdir -p "$state"
log="$state/reload.log"
data="${XDG_DATA_HOME:-$HOME/.local/share}/tanjun-desktop"

{
  echo "=== $(date -Iseconds) ==="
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
