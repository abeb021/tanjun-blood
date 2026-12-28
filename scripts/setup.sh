#!/usr/bin/env bash
# Link this checkout and the compositor config for one user. Installs missing
# Arch packages when pacman is present; never overwrites existing user config,
# state or compositor files. Does not kill processes.
#
#   bash scripts/setup.sh              # detect the compositor of this session
#   bash scripts/setup.sh --niri
#   bash scripts/setup.sh --hyprland
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
CFG="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/tanjun"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}/tanjun-desktop"
FONT_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fonts"
BIN_DIR="${XDG_BIN_HOME:-$HOME/.local/bin}"
NIRI="$CFG/niri"
HYPR="$CFG/hypr"

usage() {
  cat <<'EOF'
usage: bash scripts/setup.sh [--niri|--hyprland]
  no flag   detect the compositor of this session
EOF
}

die() {
  echo "error: $*" >&2
  exit 1
}

detect_compositor() {
  local desk="${XDG_CURRENT_DESKTOP:-}"
  if [[ -n "${NIRI_SOCKET:-}" || "${desk,,}" == *niri* ]]; then
    printf '%s' niri
  else
    printf '%s' hyprland
  fi
}

# Write stdin to dest through a temp file in the same directory. The mode is
# set before the rename so the file is never looser than requested.
write_file_atomic() {
  local dest="$1" mode="${2:-644}" tmp
  mkdir -p "$(dirname "$dest")" || return 1
  tmp="$(mktemp "$(dirname "$dest")/.$(basename "$dest").tmp.XXXXXX")" || return 1
  if ! cat >"$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  if ! chmod "$mode" "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  if ! mv -f -- "$tmp" "$dest"; then
    rm -f "$tmp"
    return 1
  fi
}

# Symlink target at dest, replacing an old symlink but never a real directory
# or file. A checkout that already lives at dest is left alone.
link_path() {
  local target="$1" dest="$2" resolved
  if [[ -d "$dest" && ! -L "$dest" ]]; then
    if [[ "$(cd "$dest" && pwd -P)" == "$(cd "$target" && pwd -P)" ]]; then
      echo "path    $dest (checkout itself)"
      return 0
    fi
    echo "error: $dest exists and is not a symlink; move it aside and re-run." >&2
    return 1
  fi
  if [[ -L "$dest" ]]; then
    resolved="$(readlink -f -- "$dest" 2>/dev/null || true)"
    if [[ -n "$resolved" && "$resolved" == "$(readlink -f -- "$target" 2>/dev/null || true)" ]]; then
      echo "link    $dest -> $target (already)"
      return 0
    fi
  elif [[ -e "$dest" ]]; then
    echo "error: $dest exists and is not a symlink; move it aside and re-run." >&2
    return 1
  fi
  mkdir -p "$(dirname "$dest")" || return 1
  ln -sfn -- "$target" "$dest" || return 1
  echo "link    $dest -> $target"
}

backup_stub() {
  local stub="$1"
  if [[ -f "$stub" ]] && ! grep -q "Tanjun" "$stub"; then
    if ! cp -p -- "$stub" "$stub.bak-before-tanjun"; then
      echo "error: could not back up $stub" >&2
      return 1
    fi
    echo "backup  $stub.bak-before-tanjun"
  fi
}

install_font() {
  local src="$ROOT/assets/tanjun-seal.ttf"
  [[ -f "$src" ]] || die "missing font: $src"
  mkdir -p "$FONT_DIR" || die "could not create $FONT_DIR"
  if ! install -m644 "$src" "$FONT_DIR/tanjun-seal.ttf"; then
    die "could not install font to $FONT_DIR/tanjun-seal.ttf"
  fi
  echo "font    $FONT_DIR/tanjun-seal.ttf"
  if command -v fc-cache >/dev/null 2>&1; then
    if ! fc-cache -f >/dev/null 2>&1; then
      echo "warning: fc-cache failed; run 'fc-cache -f' by hand." >&2
    fi
  else
    echo "note: fc-cache not found; refresh the font cache by hand if needed." >&2
  fi
}

install_wrapper() {
  mkdir -p "$BIN_DIR" || die "could not create $BIN_DIR"
  if ! write_file_atomic "$BIN_DIR/tanjun-desktop" 755 <<'EOF'
#!/bin/sh
# Run Tanjun Desktop from the linked checkout. Options such as --gpu go to
# `bloodshell run` before the config folder.
data="${XDG_DATA_HOME:-$HOME/.local/share}/tanjun-desktop"
exec bloodshell run "$@" "$data"
EOF
  then
    die "could not write $BIN_DIR/tanjun-desktop"
  fi
  echo "wrapper $BIN_DIR/tanjun-desktop"
}

seed_state() {
  mkdir -p "$CFG/tanjun" "$STATE" "$STATE/walls" || die "could not create config/state directories"
  local dest="$STATE/state.json"
  local legacy="$CFG/tanjun/state.json"
  if [[ ! -e "$dest" && ! -L "$dest" ]]; then
    if [[ -f "$legacy" ]]; then
      if ! write_file_atomic "$dest" 644 <"$legacy"; then
        die "could not migrate $legacy to $dest"
      fi
      echo "state   $dest (migrated from $legacy)"
    else
      if ! write_file_atomic "$dest" 644 <<'EOF'
{"kind":"dark","name":"monochrome"}
EOF
      then
        die "could not write $dest"
      fi
      echo "state   $dest"
    fi
  else
    echo "state   $dest (kept)"
  fi
}

# Arch only: install the runtime tools and fonts the config calls. Other
# distributions keep their own package manager and setup still links files.
install_pkgs() {
  if [[ ! -x /usr/bin/pacman || "${TANJUN_SKIP_PACKAGES:-0}" == 1 ]]; then
    return 0
  fi
  local pkgs=(
    python cliphist wl-clipboard brightnessctl playerctl libqalculate
    libnotify matugen curl fontconfig kitty yazi bluez-utils ffmpeg mpvpaper
    ttf-jetbrains-mono noto-fonts-cjk ttf-nerd-fonts-symbols
  )
  if [[ "$COMPOSITOR" == niri ]]; then
    pkgs+=(swaybg wl-gammarelay-rs xwayland-satellite)
  else
    pkgs+=(hyprpaper hyprsunset hyprshot)
  fi
  local missing=() p
  for p in "${pkgs[@]}"; do
    /usr/bin/pacman -Qq "$p" >/dev/null 2>&1 || missing+=("$p")
  done
  if [[ ${#missing[@]} -eq 0 ]]; then
    return 0
  fi
  echo "install ${missing[*]}"
  if [[ "$(id -u)" -eq 0 ]]; then
    /usr/bin/pacman -S --needed --noconfirm "${missing[@]}" || echo "warning: pacman could not install all packages" >&2
  else
    sudo /usr/bin/pacman -S --needed --noconfirm "${missing[@]}" || echo "warning: pacman could not install all packages" >&2
  fi
}

install_pam() {
  local dest="$CFG/tanjun/pam"
  if [[ ! -f "$ROOT/pam/password.conf" && ! -f "$ROOT/pam/fingerprint.conf" ]]; then
    echo "pam     $dest (no files to install)"
    return 0
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    echo "warning: python3 is not on PATH; lock will use the system login PAM service." >&2
    return 0
  fi
  if python3 "$ROOT/scripts/tanjun-pam.py" install "$ROOT/pam" "$dest" >/dev/null; then
    echo "pam     $dest"
  else
    echo "warning: could not install PAM into $dest (unsafe mode/owner or symlink); lock will use the system login PAM service." >&2
  fi
}

attach_niri() {
  local stub="$NIRI/config.kdl"
  mkdir -p "$NIRI" || die "could not create $NIRI"
  link_path "$ROOT/compositors/niri" "$NIRI/tanjun" || die "could not link niri config"
  if [[ -L "$stub" ]]; then
    die "$stub is a symlink; refusing to write through it. Remove it or let Home Manager manage it."
  fi
  if [[ -e "$stub" && ! -f "$stub" ]]; then
    die "$stub exists and is not a regular file"
  fi
  backup_stub "$stub" || die "could not back up $stub"
  if ! write_file_atomic "$stub" 644 <<'EOF'
// Tanjun Desktop. Outputs: output.kdl
include "tanjun/config.kdl"
include "output.kdl"
EOF
  then
    die "could not write $stub"
  fi
  echo "wrote   $stub"

  if [[ ! -e "$NIRI/output.kdl" && ! -L "$NIRI/output.kdl" ]]; then
    if ! write_file_atomic "$NIRI/output.kdl" 644 <<'EOF'
// Outputs. Settings → screen writes this file.
EOF
    then
      die "could not write $NIRI/output.kdl"
    fi
    echo "wrote   $NIRI/output.kdl"
  fi

  if [[ ! -e "$NIRI/tanjun-colors.kdl" && ! -L "$NIRI/tanjun-colors.kdl" ]]; then
    if ! command -v python3 >/dev/null 2>&1; then
      die "python3 is needed to seed $NIRI/tanjun-colors.kdl"
    fi
    if ! python3 "$ROOT/scripts/tanjun-paint.py" colors dark monochrome --niri >/dev/null; then
      die "could not seed $NIRI/tanjun-colors.kdl"
    fi
    if [[ ! -f "$NIRI/tanjun-colors.kdl" ]]; then
      die "$NIRI/tanjun-colors.kdl was not written"
    fi
    echo "wrote   $NIRI/tanjun-colors.kdl"
  fi
}

attach_hyprland() {
  local stub="$HYPR/hyprland.lua" theme="$HYPR/hyprland/active_theme.lua"
  mkdir -p "$HYPR/hyprland/themes/wall" || die "could not create $HYPR/hyprland/themes/wall"
  if [[ -L "$stub" ]]; then
    die "$stub is a symlink; refusing to write through it. Remove it or let Home Manager manage it."
  fi
  if [[ -e "$stub" && ! -f "$stub" ]]; then
    die "$stub exists and is not a regular file"
  fi
  backup_stub "$stub" || die "could not back up $stub"
  if ! write_file_atomic "$stub" 644 <<'EOF'
-- Tanjun Desktop. Monitors: ~/.config/hypr/monitors.lua
local home = os.getenv("HOME") or ""
local data = os.getenv("XDG_DATA_HOME") or (home .. "/.local/share")
dofile(data .. "/tanjun-desktop/compositors/hyprland/hyprland.lua")
EOF
  then
    die "could not write $stub"
  fi
  echo "wrote   $stub"

  if [[ ! -e "$theme" && ! -L "$theme" ]]; then
    if ! write_file_atomic "$theme" 644 <<'EOF'
return "hyprland.themes.dark.monochrome"
EOF
    then
      die "could not write $theme"
    fi
    echo "wrote   $theme"
  fi
}

COMPOSITOR=""
for arg in "$@"; do
  case "$arg" in
    --niri) COMPOSITOR=niri ;;
    --hyprland | --hypr) COMPOSITOR=hyprland ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "unknown option: $arg" >&2
      usage >&2
      exit 2
      ;;
  esac
done
COMPOSITOR="${COMPOSITOR:-$(detect_compositor)}"

# Refuse a symlinked compositor stub before touching any links, so a failed
# run leaves the existing setup as it was.
if [[ "$COMPOSITOR" == niri ]]; then
  [[ -L "$NIRI/config.kdl" ]] && die "$NIRI/config.kdl is a symlink; refusing to write through it. Remove it or let Home Manager manage it."
else
  [[ -L "$HYPR/hyprland.lua" ]] && die "$HYPR/hyprland.lua is a symlink; refusing to write through it. Remove it or let Home Manager manage it."
fi

if ! command -v bloodshell >/dev/null 2>&1; then
  echo "note: bloodshell is not on PATH; install it before starting a session." >&2
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo "warning: python3 is not on PATH; scripts and niri colour seeding need it." >&2
fi

install_pkgs
link_path "$ROOT" "$DATA" || die "could not link $DATA"
seed_state
install_font
install_pam
install_wrapper

shopt -s nullglob
for f in "$ROOT"/scripts/*.sh "$ROOT"/scripts/*.py \
  "$ROOT"/compositors/hyprland/scripts/*.sh \
  "$ROOT"/compositors/niri/scripts/*.sh; do
  chmod +x "$f" || die "could not make $f executable"
done
shopt -u nullglob

if [[ "$COMPOSITOR" == niri ]]; then
  attach_niri || exit 1
else
  attach_hyprland || exit 1
fi

echo
echo "attached  compositor: $COMPOSITOR"
echo "  config    $DATA -> $ROOT"
echo "  wrapper   $BIN_DIR/tanjun-desktop"
echo "  font      $FONT_DIR/tanjun-seal.ttf"
echo "  state     $STATE/state.json"
if [[ "$COMPOSITOR" == niri ]]; then
  echo "  niri      $NIRI/config.kdl"
else
  echo "  hyprland  $HYPR/hyprland.lua"
fi
echo
echo "Next: start a new session or run: bloodshell run \"$DATA\""
echo "Reload edits with: bloodshell reload"
echo "Pins (optional): $CFG/tanjun/config.json"
echo "Lock uses $CFG/tanjun/pam when installed, otherwise the system login PAM service."
