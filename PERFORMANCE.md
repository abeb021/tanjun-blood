# Performance: Tanjun (Quickshell) vs Tanjun Desktop (bloodshell)

Measured on the laptop (Intel Core i5-12450H, kernel 7.4.0) with both shells
driving the same Tanjun config and state. Each run used an isolated nested
Hyprland compositor at 1920x1200, scale 1.25, with GPU rendering enabled for
both shells. Three alternating runs per shell; values below are medians.
Recorded with bloodshell 0.1.5; v0.1.6 adds the upstream idle-reclaim and
hot-path reductions, so this is the conservative comparison.

| Metric | Tanjun (Quickshell 0.3.2) | Tanjun Desktop (bloodshell 0.1.5) | Change |
|---|---:|---:|---:|
| Startup to IPC ready | 392 ms (383–419) | 51 ms (49–81) | ~7.6x faster |
| Idle PSS (8 s after ready) | 147.2 MB | 15.2 MB | ~9.7x lower |
| Idle RSS (8 s after ready) | 197.6 MB | 24.8 MB | ~8.0x lower |
| Idle CPU, one core, 10 s window | 0.77% (0.48–1.91%) | 0.096% | ~8x lower |
| Peak PSS with panels open | 160.3 MB | 19.2 MB | ~8.3x lower |
| Processes at idle | 2 (quickshell + `nmcli monitor`) | 1 (`bloodshell`) | -1 |
| Shell config source | 18,019 lines / 1.1 MB | 13,506 lines / 848 KB | -25% lines / -23% size |
| Engine Nix closure | 1.03 GiB | 629 MiB | -38% |

Notes:

- Startup is wall time from spawning the shell until `ipc call tanjun ping`
  returns `ok`.
- Peak PSS was sampled while opening and closing the launcher, settings,
  sidebar and overview, one after another.
- The idle CPU measurement covers a 10-second window after the shell has been
  idle for 8 seconds.
- The old shell spawned `nmcli monitor` as a persistent child; it is included
  in its process count and memory/CPU numbers.
- Source counts cover only the shell configuration/scripts, not the engine or
  its runtime dependencies. Closure sizes come from `nix path-info -S` and
  include Nix dependencies.
