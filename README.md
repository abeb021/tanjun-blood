# Tanjun Blood

Tanjun Blood is the Tanjun desktop configuration ported to the
[bloodshell](https://github.com/NachoOsella/bloodshell) engine. It is a
configuration repository, not an engine or a fork of bloodshell: the engine is
a separate program, and this repository contains the layers, themes, scripts
and compositor integration that run on top of it.

## What is in this repository

- Lua configuration for bloodshell (`init.lua`, `config.lua`, `theme.lua`,
  `state.lua`, `motion.lua`, `ipc.lua`, `lock.lua`, ...). The repository root is
  the bloodshell config folder.
- Eleven named color palettes in `themes/`, plus **From wall** generated from
  the wallpaper with `matugen`.
- Compositor configuration for **niri** (`compositors/niri/`) and **Hyprland**
  (`compositors/hyprland/`), using the same keys and layout as the original
  Tanjun.
- `scripts/tanjun-paint.py` for wallpaper and color application,
  `scripts/tanjun-calc.sh`, `scripts/clip-decode.sh` and `scripts/bluetooth.sh`.
- The `Tanjun Seal` font in `assets/tanjun-seal.ttf`.
- `nix/` packaging with a flake package, Home Manager module and NixOS module.

## Prerequisites

- [bloodshell](https://github.com/NachoOsella/bloodshell) on `PATH` with the
  `tanjun` integration branch of the fork (PR #5 niri support + PR #6 private
  PAM lock): `github:abeb021/bloodshell/tanjun` (or build that branch from
  source). The flake input uses it until both PRs merge upstream.
- A Wayland session running **niri** or **Hyprland**.
- Common runtime tools: `bash`, `python3`, `cliphist`, `wl-clipboard`,
  `brightnessctl`, `playerctl`, `libnotify` (`notify-send`), `matugen`
  (for **From wall**), `curl` (weather), `fontconfig` (`fc-cache`), `bluez`
  (Bluetooth), `ffmpeg` (video wallpapers/thumbnails), `mpvpaper` (video
  wallpapers), `kitty` and `yazi` (terminal and files), and the fonts
  `JetBrains Mono`, `Noto Sans CJK JP` and `Symbols Nerd Font`. `qalc` is
  optional; `tanjun-calc.sh` falls back to Python.
- Compositor helpers: niri uses `swaybg`, `wl-gammarelay-rs` and
  `xwayland-satellite`; Hyprland uses `hyprpaper`, `hyprsunset` and
  `hyprshot`.
- For the optional screen lock, `libpam` must be present (the Nix package puts
  it on the binary's RUNPATH). See [Lock](#lock) below.

`scripts/setup.sh` links files and writes config stubs; it does not start or
stop any process. On Arch it installs missing runtime tools and fonts with
`pacman`; other distributions only link files.

## Run directly

From this checkout, without installing anything:

```sh
bloodshell run .
bloodshell check .
bloodshell shot . out.png
```

The compositor keybinds and autostart in `compositors/` call:

```sh
bloodshell run "$HOME/.local/share/tanjun-blood"
bloodshell ipc call tanjun toggleLauncher
bloodshell ipc call tanjun toggleSidebar
bloodshell reload
```

The IPC group remains `tanjun` and the verb names are unchanged from the
Quickshell build (`toggleLauncher`, `toggleSidebar`, `toggleAudio`,
`toggleNetwork`, `toggleCalendar`, `toggleBattery`, `toggleStats`,
`toggleNotify`, `toggleClipboard`, `toggleSettings`, `toggleOverview`,
`confirmOverview`, `toggleDnd`, `closeMenus`, `lock`, `logout`, `setTheme`,
...). `bloodshell ipc list` shows the functions registered by the running
config.

## Non-Nix setup

```sh
bash scripts/setup.sh --niri       # or --hyprland
bash scripts/setup.sh              # detect from the current session
```

The script:

- links this checkout to `${XDG_DATA_HOME:-$HOME/.local/share}/tanjun-blood`;
- writes the `tanjun-blood` launcher to `${XDG_BIN_HOME:-$HOME/.local/bin}`
  (it runs `bloodshell run` with the linked checkout);
- installs `Tanjun Seal` to `${XDG_DATA_HOME:-$HOME/.local/share}/fonts/` and
  refreshes the font cache when `fc-cache` is available;
- creates `${XDG_STATE_HOME:-$HOME/.local/state}/tanjun/walls`, seeds
  `state.json` when missing (migrating the legacy
  `${XDG_CONFIG_HOME:-$HOME/.config}/tanjun/state.json` if present and never
  overwriting an existing state or config), and installs `password.conf` /
  `fingerprint.conf` privately into
  `${XDG_CONFIG_HOME:-$HOME/.config}/tanjun/pam` with `scripts/tanjun-pam.py`
  (refusing unsafe modes or symlinks);
- writes the compositor stub (`~/.config/niri/config.kdl` or
  `~/.config/hypr/hyprland.lua`), backing up a non-Tanjun regular file to
  `*.bak-before-tanjun` and refusing to write through a symlinked stub;
- for niri, links `compositors/niri` to `~/.config/niri/tanjun`, creates
  `output.kdl` if needed and seeds `tanjun-colors.kdl` when it is missing;
- for Hyprland, creates the wall theme directory and default
  `active_theme.lua` when missing.

It does not modify your running session or overwrite existing
`output.kdl` / `active_theme.lua` / `tanjun-colors.kdl`.

After setup, start a new compositor session (or run `bloodshell run
"$HOME/.local/share/tanjun-blood"` / `tanjun-blood`). Compositor config changes
take effect on session start; `Super+Shift+R` runs `bloodshell reload` for the
shell config. If you use a custom `XDG_CONFIG_HOME`, adjust
`~/.config/niri/tanjun-colors.kdl` in `compositors/niri/config/layout.kdl` and
the `~/.config` output paths in `matugen/` accordingly.

## Nix

The flake exposes a package, a Home Manager module and a NixOS module. Add the
repository as a flake input:

```nix
{
  inputs.tanjun-blood = {
    url = "github:abeb021/tanjun-blood";
    inputs.nixpkgs.follows = "nixpkgs";
  };
}
```

Build or run the wrapped config:

```sh
nix build .#
nix run .#
```

`packages.<system>.default` (`tanjun-blood`) installs the configuration tree
and a `tanjun-blood` wrapper around `bloodshell run`. The wrapper uses
`${XDG_DATA_HOME:-$HOME/.local/share}/tanjun-blood` when that link exists
(Home Manager or `setup.sh`) and otherwise falls back to the packaged config.
`packages.<system>.tanjun-seal-font` installs the font.

### Home Manager

```nix
{ inputs, ... }:
{
  imports = [ inputs.tanjun-blood.homeManagerModules.default ];

  programs.tanjun-blood = {
    enable = true;
    compositor = "niri"; # or "hyprland" (default)
    # checkout = "/home/you/Programming/tanjun-blood"; # live edits
  };
}
```

The module installs the wrapper, engine, seal font, helper tools and the
runtime fonts, links `${xdg.dataHome}/tanjun-blood` to `checkout`, creates the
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
  imports = [ inputs.tanjun-blood.nixosModules.default ];

  programs.tanjun-blood = {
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

## Migration from Quickshell Tanjun

- **Pins, state and wallpapers are preserved.** Pins stay in
  `~/.config/tanjun/config.json`; writes keep unknown sections and nested keys,
  and a malformed `config.json` is left untouched instead of being overwritten
  with defaults. State moves from the legacy `~/.config/tanjun/state.json`
  fallback to `~/.local/state/tanjun/state.json`, and wallpapers live in
  `~/.local/state/tanjun/walls` (the legacy
  `~/.config/hypr/assets/wallpapers` directory is still found by the paint
  script). `matugen` still writes its palette to
  `~/.local/state/tanjun/palette.json` and the compositor color strips to their
  old paths.
- **IPC names are unchanged**, but the command is now
  `bloodshell ipc call tanjun <verb>` instead of
  `quickshell ipc --any-display call tanjun <verb>`. The compositor files in
  `compositors/` have already been updated. The reload shortcut now runs
  `bloodshell reload`.
- **Startup changed.** Compositor autostart launches
  `bloodshell run "$XDG_DATA_HOME/tanjun-blood"` (falling back to
  `$HOME/.local/share/tanjun-blood`) instead of `quickshell`. The old
  `~/.local/share/tanjun` and `~/.config/quickshell` links are no longer used
  and can be removed after switching.
- **Lock changed.** Bloodshell's lock is experimental and off unless the
  config enables `lock_screen`. It checks passwords through PAM via
  `bloodshell verify-password`. When
  `${XDG_CONFIG_HOME:-$HOME/.config}/tanjun/pam/password.conf` exists (installed
  by `setup.sh`, the Nix modules, or Tanjun before) the lock uses that private
  directory and service; otherwise it falls back to the system `login`
  service. The `pam/` files keep Tanjun's faillock + unix stack. Fingerprint
  unlocking is not wired separately: it only works if the chosen PAM stack
  invokes `pam_fprintd` (the separate `fingerprint.conf` attempt from
  Quickshell would need engine support for two concurrent PAM conversations),
  and dead keys have the limitations documented in bloodshell's lock
  documentation.
- **Compositor configs moved.** The stubs and keybinds read files from
  `compositors/` in this repository; if you had copied rules into your own
  compositor config, replace `quickshell` IPC calls with `bloodshell ipc call
  tanjun ...` and the old `~/.local/share/tanjun/...` paths with
  `~/.local/share/tanjun-blood/...` (or `${XDG_DATA_HOME:-$HOME/.local/share}/tanjun-blood/...`).
- **Engine requirement.** niri handling needs PR #5 and the private PAM lock
  needs PR #6 (both in `abeb021/bloodshell/tanjun` until merged upstream).
  One bloodshell instance runs per Wayland display, matching the compositor's
  IPC socket.

## Credits

- [bloodshell](https://github.com/NachoOsella/bloodshell) is the Wayland
  desktop engine (Lua configuration, Blood implementation) by its upstream
  authors.
- [Tanjun-shell](https://github.com/abeb021/Tanjun-shell) is the original
  Quickshell Tanjun configuration whose look, themes, scripts and compositor
  integration this repository ports.
