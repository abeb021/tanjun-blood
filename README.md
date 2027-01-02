<div align="center">
  <img src="./assets/tanjun-seal.png" alt="Tanjun Desktop seal" width="128">

# Tanjun Desktop

**calm desktop. Blood engine.**

The Tanjun shell as a single GPU-rendered Wayland process — rebuilt on the native Blood engine.
7.6× faster to start, 9.7× less idle memory, ~8× lower idle CPU. Same Tanjun config, state, pins and PAM.

[![GitHub](https://img.shields.io/badge/GitHub-abeb021%2Ftanjun--desktop-0c0c0c?style=flat-square&logo=github)](https://github.com/abeb021/tanjun-desktop)
[![bloodshell 0.1.6](https://img.shields.io/badge/engine-bloodshell%200.1.6-dc1f3a?style=flat-square)](https://github.com/NachoOsella/bloodshell)
[![Blood](https://img.shields.io/badge/language-Blood-7a1020?style=flat-square)](https://blood-lang.org/)
[![Lua](https://img.shields.io/badge/config-Lua-2c2d72?style=flat-square&logo=lua&logoColor=white)](#whats-inside)
[![niri + Hyprland](https://img.shields.io/badge/Wayland-niri%20%2B%20Hyprland-ffbc00?style=flat-square&logo=wayland&logoColor=black)](#whats-inside)
[![GPU rendered](https://img.shields.io/badge/rendering-GPU-2ea44f?style=flat-square)](#performance)
[![11 themes](https://img.shields.io/badge/themes-11%20%2B%20From%20wall-8b5cf6?style=flat-square)](#whats-inside)

[![7.6× faster startup](https://img.shields.io/badge/startup-7.6%C3%97%20faster-dc1f3a?style=flat-square)](#performance)
[![9.7× less memory](https://img.shields.io/badge/idle%20memory-9.7%C3%97%20less-dc1f3a?style=flat-square)](#performance)
[![~8× less CPU](https://img.shields.io/badge/idle%20CPU-~8%C3%97%20less-dc1f3a?style=flat-square)](#performance)
[![one process](https://img.shields.io/badge/processes-1-2ea44f?style=flat-square)](#performance)

[Performance](#performance) · [Quickstart](#quickstart) · [Features](#whats-inside) · [Non-Nix setup](#non-nix-setup) · [Nix](#nix) · [IPC](#ipc) · [Migration](#migration-from-quickshell-tanjun) · [Credits](#credits)

</div>

> **Same Tanjun. A fraction of the footprint.** Tanjun Desktop is the Tanjun
> shell configuration ported to the
> [bloodshell](https://github.com/NachoOsella/bloodshell) engine. It is a
> configuration repository, not an engine or a fork of bloodshell: the engine is
> a separate program, and this repository contains the layers, themes, scripts
> and compositor integration that run on top of it. Your existing `config.json`,
> pins, state and PAM stack stay where they are. See
> [PERFORMANCE.md](PERFORMANCE.md) for the full comparison with the old
> Quickshell Tanjun.

---

## Performance

**Same desktop. A fraction of the footprint.**

The whole desktop — bar, popouts, launcher, clipboard, overview, sidebar,
settings, notifications, OSD, lock, polkit agent and idle/night-light — now
lives in one GPU-rendered `bloodshell` process instead of a Quickshell process
plus a helper. Measured on the laptop (Intel Core i5-12450H, kernel 7.4.0)
with both shells driving the same Tanjun config and state, in an isolated
nested Hyprland at 1920×1200, scale 1.25, GPU rendering, three alternating
runs; values are medians. The comparison was recorded on bloodshell 0.1.5;
the flake now pins bloodshell v0.1.6, which adds further idle-reclaim and
hot-path reductions upstream.

| Metric | Tanjun (Quickshell 0.3.2) | Tanjun Desktop (bloodshell 0.1.5) | Change |
|---|---:|---:|---:|
| Startup to IPC ready | 392 ms (383–419) | 51 ms (49–81) | **~7.6× faster** |
| Idle PSS (8 s after ready) | 147.2 MB | 15.2 MB | **~9.7× lower** |
| Idle RSS (8 s after ready) | 197.6 MB | 24.8 MB | **~8.0× lower** |
| Idle CPU, one core, 10 s window | 0.77% (0.48–1.91%) | 0.096% | **~8× lower** |
| Peak PSS with panels open | 160.3 MB | 19.2 MB | **~8.3× lower** |
| Processes at idle | 2 (`quickshell` + `nmcli monitor`) | 1 (`bloodshell`) | **−1** |
| Shell config source | 18,019 lines / 1.1 MB | 13,506 lines / 848 KB | **−25% lines / −23% size** |
| Engine Nix closure | 1.03 GiB | 629 MiB | **−38%** |

> **392 → 51 ms · 147 → 15 MB · 0.77 → 0.096% CPU · 11 themes.**
> One process, GPU-rendered, themes in plain JSON.

The old shell spent 147 MB sitting idle and needed a separate `nmcli monitor`
process to keep its network state fresh. Tanjun Desktop idles in 15 MB, starts
in 51 ms and peaks under 20 MB even with every panel opened. Full methodology
and notes are in [PERFORMANCE.md](PERFORMANCE.md); the launch film uses only
these measured values.

---

## Quickstart

Install [bloodshell](https://github.com/NachoOsella/bloodshell) v0.1.6 or newer
on `PATH` and run a Wayland session on **niri** or **Hyprland**. The usual
runtime set is `bash`, `python3`, `cliphist`, `wl-clipboard`, `brightnessctl`,
`playerctl`, `libnotify` (`notify-send`), `matugen` for **From wall**, `curl`
for weather and translation, `fontconfig` (`fc-cache`), `bluez`, `ffmpeg`,
`mpvpaper`, `kitty`, `yazi`, and the fonts `JetBrains Mono`, `Noto Sans CJK JP`
and `Symbols Nerd Font`; `qalc` is optional because `tanjun-calc.sh` falls back
to Python. Compositor helpers are `swaybg`, `wl-gammarelay-rs` and
`xwayland-satellite` for niri, and `hyprpaper`, `hyprsunset` and `hyprshot`
for Hyprland. The optional lock needs `libpam` on the binary's RUNPATH (the Nix
package provides it); see the [lock notes](#migration-from-quickshell-tanjun).

From this checkout, without installing anything:

```sh
bloodshell run .
bloodshell check .
bloodshell shot . out.png
```

The compositor keybinds and autostart in `compositors/` call:

```sh
bloodshell run "$HOME/.local/share/tanjun-desktop"
bloodshell ipc call tanjun toggleLauncher
bloodshell ipc call tanjun toggleSidebar
bloodshell reload
```

`scripts/setup.sh` links files and writes config stubs; it does not start or
stop any process. On Arch it installs missing runtime tools and fonts with
`pacman`; other distributions only link files.

---

## What's inside

### One shell, one process

Tanjun Desktop draws a minimal top bar with hover and click popouts for clock,
load, volume/output device, network, battery, notifications and tray, plus an
OSD, overview with live previews, sidebar drawer, settings, lock screen, polkit
agent, idle management and scheduled night light. The bar itself is draggable
to any screen edge and tiled windows resize with it. Everything is rendered on
the GPU through bloodshell's native Vulkan/OpenGL ES backend, with one process
per Wayland display; keybinds, autostart and window/layer rules match niri and
Hyprland. A desktop notification warns once when the battery drops to 15%
while discharging.

### Launcher

One field searches apps, files and the views below, with launch counts and
recency shaping the list. Built-in entries for `storage`, `clipboard`,
`translator` and `emoji` sit at the end of app search like ordinary apps. The
launcher also recognizes text typed with the Russian ЙЦУКЕН layout: `ыещкфпу`
finds `storage` after normal matches.

| Input | What it gives you |
|---|---|
| `= 12 * 12` | Calculator answer; Enter copies it |
| `;` | Clipboard history with search, filters and previews |
| `%` | Interactive storage chart with Trash |
| `!` | Side-by-side translator |
| `+` | Emoji picker with search, favorites and skin tones |
| `:3000` | The program listening on that port; Enter quits it |
| `?` | Web search or URL |
| `/` | Session actions: lock, logout, reboot, shutdown, DND, settings, views |
| `@` | Media controls and Spotify search |

The empty state is a rest card with clock, weather, media transport and a
compact map of the modes.

### Clipboard, storage, translator and emoji

**Clipboard** keeps the last clips with filter tabs for All, Pinned, Links,
Code and Images. Code previews are syntax-highlighted; links get an open
action; colors render as swatches; images are decoded through `clip-decode.sh`.
Pins and seen times persist under the Tanjun state directory, and copied
content stays out of process arguments.

**Storage** scans Home asynchronously and draws a clickable two-ring chart:
hover a slice for its name and size, click inner slices to select or enter
folders, click outer slices to jump into subfolders, and watch folder/list
transitions animate. The list filters by name, resizes with rescan, reveals
items in the file manager, and moves files or folders to the FreeDesktop Trash
with confirmation via `scripts/tanjun-storage.py`.

**Translator** shows source text on the left and the translation on the right,
auto-detects the source language, cycles target languages, updates as you
type, and copies the result with `Ctrl+Enter`.

**Emoji** (`+`) opens a scrollable grid of about 2,000 emoji, ordered by
category with monochrome symbols last. Search by name, keyword, slang or
`:shortcode:`; matching covers exact/prefix/word hits, fuzzy subsequences and
one-edit typos. `Left`/`Right` (or `Tab`/`Shift+Tab`, `Ctrl+F`/`Ctrl+B`) move
sideways, `Up`/`Down` keep the column, `PageUp`/`PageDown` move a page, the mouse wheel
and right-hand scrollbar scroll the grid, `Enter` or a click copies the glyph,
and `Ctrl+T` cycles the six skin tones. On an empty query favorites form their
own section above recent picks and the rest of the catalog. Hovering selects a
tile, clicking copies it, and right-clicking (or `Ctrl+P`) pins or unpins it.
The scrollbar thumb can be dragged (clicking the track jumps). Favorites,
recents and skin tone persist in `$XDG_STATE_HOME/tanjun/emoji.json`.

### Themes and appearance

Eleven named JSON palettes ship out of the box: Monochrome, Obsidian, Gray,
Deep Blue, Emerald, Golden Amber, Fiery Sunset, Rose Pink, Blood, Mocha and
Macchiato. **From wall** generates a palette from the current wallpaper with
`matugen`. Minimal and Chrome styles, UI/JP/icon fonts, motion presets, bar
edge, Material/glass blur and hover menus are configurable from settings and
the sidebar drawer, alongside real per-core CPU meters, clickable memory
usage reports in MB with top programs, presets, DND and a wallpaper picker.

### Compositor layout and keybinds

`compositors/niri/` and `compositors/hyprland/` share the same key layout and
window rules. Defaults include `Super+A` launcher, `Super+V` clipboard,
`Super+Space` keyboard layout switch and `Super+Shift+R` shell reload; boot
and session actions live in the compositor configs.

### Repository map

| Path | What it is |
|---|---|
| `init.lua`, `config.lua`, `theme.lua`, `state.lua`, `motion.lua`, `ipc.lua`, `lock.lua`, ... | Lua configuration for bloodshell; the repository root is the bloodshell config folder |
| `themes/` | Eleven named palettes (dark and white) plus **From wall** via `matugen` |
| `compositors/niri/`, `compositors/hyprland/` | niri and Hyprland configs, keybinds, autostart, rules |
| `scripts/` | Wallpaper/color application (`tanjun-paint.py`), calculator, clipboard decode, Bluetooth helper, storage scanner/trash, port lookup, PAM installer and `setup.sh` |
| `assets/tanjun-seal.ttf`, `assets/tanjun-seal.png` | Tanjun Seal font and launch film seal emblem |
| `nix/` | Flake package, Home Manager module, NixOS module |
| `PERFORMANCE.md` | Benchmark methodology and measurements |

---

## Non-Nix setup

Run `bash scripts/setup.sh --niri`, `bash scripts/setup.sh --hyprland`, or
`bash scripts/setup.sh` with no flag to detect the current session. The script
links this checkout to `${XDG_DATA_HOME:-$HOME/.local/share}/tanjun-desktop`
and writes the `tanjun-desktop` launcher to
`${XDG_BIN_HOME:-$HOME/.local/bin}`, which runs `bloodshell run` with the
linked checkout. It installs `Tanjun Seal` to
`${XDG_DATA_HOME:-$HOME/.local/share}/fonts/` and refreshes the font cache when
`fc-cache` is available.

It creates `${XDG_STATE_HOME:-$HOME/.local/state}/tanjun/walls`, seeds
`state.json` when missing (migrating the legacy
`${XDG_CONFIG_HOME:-$HOME/.config}/tanjun/state.json` if present and never
overwriting an existing state or config), and installs `password.conf` /
`fingerprint.conf` privately into `${XDG_CONFIG_HOME:-$HOME/.config}/tanjun/pam`
with `scripts/tanjun-pam.py` (refusing unsafe modes or symlinks). It writes
the compositor stub (`~/.config/niri/config.kdl` or
`~/.config/hypr/hyprland.lua`), backing up a non-Tanjun regular file to
`*.bak-before-tanjun` and refusing to write through a symlinked stub. For niri
it links `compositors/niri` to `~/.config/niri/tanjun`, creates `output.kdl` if
needed and seeds `tanjun-colors.kdl` when missing; for Hyprland it creates the
wall theme directory and default `active_theme.lua` when missing.

It does not modify your running session or overwrite existing `output.kdl` /
`active_theme.lua` / `tanjun-colors.kdl`. After setup, start a new compositor
session (or run `bloodshell run "$HOME/.local/share/tanjun-desktop"` /
`tanjun-desktop`). Compositor config changes take effect on session start;
`Super+Shift+R` runs `bloodshell reload` for the shell config, or starts
bloodshell if it is not running. If you use a
custom `XDG_CONFIG_HOME`, adjust `~/.config/niri/tanjun-colors.kdl` in
`compositors/niri/config/layout.kdl` and the `~/.config` output paths in
`matugen/` accordingly.

---

## Nix

The flake exposes a package, a Home Manager module and a NixOS module. Add the
repository as a flake input:

```nix
{
  inputs.tanjun-desktop = {
    url = "github:abeb021/tanjun-desktop";
    inputs.nixpkgs.follows = "nixpkgs";
  };
}
```

Build or run the wrapped config:

```sh
nix build .#
nix run .#
```

`packages.<system>.default` (`tanjun-desktop`) installs the configuration tree
and a `tanjun-desktop` wrapper around `bloodshell run`. The wrapper uses
`${XDG_DATA_HOME:-$HOME/.local/share}/tanjun-desktop` when that link exists
(Home Manager or `setup.sh`) and otherwise falls back to the packaged config.
`packages.<system>.tanjun-seal-font` installs the font.

### Home Manager

```nix
{ inputs, ... }:
{
  imports = [ inputs.tanjun-desktop.homeManagerModules.default ];

  programs.tanjun-desktop = {
    enable = true;
    compositor = "niri"; # or "hyprland" (default)
    # checkout = "/home/you/Programming/tanjun-desktop"; # live edits
  };
}
```

The module installs the wrapper, engine, seal font, helper tools and the
runtime fonts, links `${xdg.dataHome}/tanjun-desktop` to `checkout`, creates the
state and walls directories, migrates a legacy state file when the new one is
missing (seeding defaults only when both are absent), and writes the same
compositor stub as `setup.sh`. PAM files are installed under
`${xdg.configHome}/tanjun/pam` (mode 0600), so a custom `XDG_CONFIG_HOME`
works. `checkout` defaults to the pinned flake source; point it at a local
clone to edit without rebuilding. Disable the old `programs.tanjun` module when
switching, because both write the same compositor stub and data/state paths.

### NixOS

```nix
{ inputs, ... }:
{
  imports = [ inputs.tanjun-desktop.nixosModules.default ];

  programs.tanjun-desktop = {
    enable = true;
    compositor = "niri";
  };
}
```

The NixOS module adds the engine, config package, seal font, runtime packages,
runtime fonts (with fontconfig) and enables the matching compositor and
portal/UPower/rtkit defaults. It does not create per-user links or compositor
stubs; use the Home Manager module or `scripts/setup.sh` for those. Do not
enable `programs.bloodshell` as well, as its systemd service would start a
second instance with the default config path.

---

## IPC

The IPC group remains `tanjun` and the verb names are unchanged from the
Quickshell build (`toggleLauncher`, `toggleSidebar`, `toggleAudio`,
`toggleNetwork`, `toggleCalendar`, `toggleBattery`, `toggleStats`,
`toggleNotify`, `toggleClipboard`, `toggleSettings`, `toggleOverview`,
`confirmOverview`, `toggleDnd`, `closeMenus`, `lock`, `logout`, `setTheme`,
...). Launcher view helpers `openStorage`, `openClipboardView`,
`openTranslator` and `openEmoji` are also available. `bloodshell ipc list`
shows the functions registered by the running config.

```sh
bloodshell ipc call tanjun ping            # ok
bloodshell ipc call tanjun toggleLauncher
bloodshell ipc call tanjun openStorage
```

---

## Migration from Quickshell Tanjun

### Pins, state and wallpapers

Pins stay in `~/.config/tanjun/config.json`; writes keep unknown sections and
nested keys, and a malformed `config.json` is left untouched instead of being
overwritten with defaults. State moves from the legacy
`~/.config/tanjun/state.json` fallback to `~/.local/state/tanjun/state.json`,
and wallpapers live in `~/.local/state/tanjun/walls` (the legacy
`~/.config/hypr/assets/wallpapers` directory is still found by the paint
script). `matugen` still writes its palette to `~/.local/state/tanjun/palette.json`
and the compositor color strips to their old paths.

### IPC and startup

IPC names are unchanged, but the command is now
`bloodshell ipc call tanjun <verb>` instead of
`quickshell ipc --any-display call tanjun <verb>`. The compositor files in
`compositors/` have already been updated, and the reload shortcut now runs
`bloodshell reload`. Compositor autostart launches
`bloodshell run "$XDG_DATA_HOME/tanjun-desktop"` (falling back to
`$HOME/.local/share/tanjun-desktop`) instead of `quickshell`; the old
`~/.local/share/tanjun` and `~/.config/quickshell` links are no longer used and
can be removed after switching.

### Lock and PAM

Bloodshell's built-in lock is configured by `lock_screen` in this config. It
checks passwords through PAM via `bloodshell verify-password`. When
`${XDG_CONFIG_HOME:-$HOME/.config}/tanjun/pam/password.conf` exists (installed
by `setup.sh`, the Nix modules, or Tanjun before) the lock uses that private
directory with `pam = "password.conf"`; otherwise it falls back to the system
`login` service. The `pam/` files keep Tanjun's faillock + unix stack.
Fingerprint unlocking is not wired separately: it only works if the chosen PAM
stack invokes `pam_fprintd` (the separate `fingerprint.conf` attempt from
Quickshell would need engine support for two concurrent PAM conversations), and
dead keys have the limitations documented in bloodshell's lock documentation.

### Compositor configs and engine

The stubs and keybinds read files from `compositors/` in this repository; if
you had copied rules into your own compositor config, replace `quickshell` IPC
calls with `bloodshell ipc call tanjun ...` and the old
`~/.local/share/tanjun/...` paths with `~/.local/share/tanjun-desktop/...` (or
`${XDG_DATA_HOME:-$HOME/.local/share}/tanjun-desktop/...`). Tanjun Desktop
needs bloodshell v0.1.6 or newer from
[NachoOsella/bloodshell](https://github.com/NachoOsella/bloodshell); one
bloodshell instance runs per Wayland display, matching the compositor's IPC
socket.

---

## Credits

[bloodshell](https://github.com/NachoOsella/bloodshell) is the Wayland desktop
engine (Lua configuration, Blood implementation) by its upstream authors;
[Blood](https://blood-lang.org/) is the language and native UI engine beneath
it. [Tanjun-shell](https://github.com/abeb021/Tanjun-shell) is the original
Quickshell Tanjun configuration whose look, themes, scripts and compositor
integration this repository ports.
