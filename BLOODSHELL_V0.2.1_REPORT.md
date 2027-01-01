# bloodshell v0.1.5 → v0.2.1 benchmark and regression report

Reported by: `abeb021` (Tanjun Desktop, NixOS)  
Date: 2027-01-01  
Upstream baseline: `NachoOsella/bloodshell` `v0.2.1` (`bca1f4f`)

## TL;DR

- There are real regressions/inaccuracies in `v0.2.1` on this NixOS setup, not only new features:
  1. The Nix package does not include `vulkan-loader` in its runtime dependencies, so `libvulkan.so.1` cannot be `dlopen()`-ed and bloodshell silently falls back to OpenGL ES (`libgallium` / `libLLVM`).
  2. Idle reclaim (`App.rest`) is repeatedly postponed by the 2-second CPU/RAM widget in the Tanjun bar. `Cache.wakes` counted every shaping/raster/metrics cache miss instead of actual native font opens/reopens, so periodic text updates kept pushing `rest_at` out or made reclaim run in bursts.
  3. The GiB suffix (`7.8G`) bypasses the fast numeric-text path, causing HarfBuzz shaping and font reopens after an idle rest for values that only differ in digits.
- Fixed in our fork `abeb021/bloodshell` main (`a5290a9`) and submitted as three focused PRs:
  - https://github.com/NachoOsella/bloodshell/pull/32 — add `vulkan-loader` to Nix runtime dependencies
  - https://github.com/NachoOsella/bloodshell/pull/33 — rearm idle rest only on actual native font opens/reopens
  - https://github.com/NachoOsella/bloodshell/pull/34 — treat the GiB suffix as fast numeric text
- After fixes, idle memory is lower and stable on the Tanjun config: median 8 s PSS/RSS is **14.4 / 17.2 MB** vs **16.6 / 20.0 MB** for v0.1.5, and ~**12.9 / 14.2 MB** at 40 s. The remaining CPU cost is ~0.2–0.3% of one core vs ~0.1% for v0.1.5; see “Remaining work”.

## Benchmark setup

- Machine: laptop, Intel Core i5-12450H (Intel ADL GT2), kernel 7.4.0, NixOS.
- Isolated nested Hyprland: 1920×1200 at scale 1.25, GPU rendering (Vulkan).
- Config: Tanjun Desktop snapshot from the published `PERFORMANCE.md` measurement (`b5d2482`), same state/theme (`minimal`, dark, `glass = false`).
- Three alternating runs per version, median reported unless noted.
- Startup was re-measured separately with five alternating runs using a short readiness probe.
- The machine had background desktop load (Firefox/OpenCode); absolute startup timings were noisy on busy rounds, so the clean 5-run medians are reported below.

## Problems found

### 1. Nix package misses `vulkan-loader`

On NixOS the packaged binary could not find `libvulkan.so.1` even though Mesa’s Vulkan ICDs were present under `/run/opengl-driver/share/vulkan/icd.d`. It fell back to OpenGL ES, which pulled in Mesa/Gallium and LLVM:

- Before: `drawing: GPU, Mesa Intel(R) Graphics (ADL GT2)` with `libgallium`/`libLLVM` resident.
- After adding `vulkan-loader` to `runtimeDependencies` and rebuilding: `drawing: GPU, Vulkan, Intel(R) Graphics (ADL GT2)` without needing `LD_LIBRARY_PATH`.

The loader is only opened with `dlopen("libvulkan.so.1")`, so `autoPatchelfHook` cannot discover it from dynamic dependencies; it has to be listed in `runtimeDependencies`. This also affects the memory footprint: the OpenGL fallback keeps substantially more RSS resident before reclaim.

### 2. Idle reclaim race / churn

`Cache.wakes` was incremented on every new shaping cache miss, glyph rasterization and metrics lookup. `App.draw()` compared it to `font_wakes` and called `rest_soon()` every time it changed. With a bar that reads `system.cpu`/`system.memory`, the text changes every 2 seconds; each new string could trigger a cache miss and therefore another `rest_soon()`, resetting the 2-second deadline.

Observed effects on v0.2.1:

- 8 s idle samples were bimodal/unstable: PSS **11.3–27.4 MB**, RSS **12.6–56.6 MB** depending on whether the rest timer won the race against the next 2-second update.
- After a rest eventually ran, memory oscillated between roughly `11–12 MB` and `16 MB` PSS while the 2-second updates continued.
- Idle CPU was ~0.3–0.48% of one core vs ~0.10% on v0.1.5. Profiling individual `App.rest()` calls showed ~13–18 ms per call (painter/GPU rest ~6–9 ms, heap trim ~5 ms, runtime ~1 ms), so repeated reclaim is measurable even if each call is short.

Fix in PR #33:

- Added `bs_font_wakes()` in `engine/csrc/text.c`; it increments only in `awake()`/`open_pattern()` when a native face is actually opened or reopened.
- `Cache.wakes()` now queries that native counter instead of counting shaping/raster/metrics cache misses in Blood.
- `App.draw()` no longer pushes out an already scheduled `rest_at` when fonts wake.
- Updated the relevant note in `docs/decisions.md`.

### 3. GiB suffix bypasses fast numeric text

`is_fast_num_byte()` covered digits and punctuation for clocks/counters/percentages, but not the `G` emitted by `fmt_gib()` (`7.8G`). Every memory readout change therefore went through full HarfBuzz shaping; after a rest, that reopened font faces just to draw the same tabular glyphs. PR #34 adds `G` (`0x47`) to the fast numeric bytes.

## What changed between v0.1.5 and v0.2.1

Not only features. The upstream range includes:

- **Performance / memory (v0.1.6):** idle reclaim, static background layers, Lua VM changes, Vulkan/font/hot-path reductions, allocator tuning; benchmark/docs updates.
- **Bug fixes:** lock review refresh/sleep guard preservation; test fixes for Arch and flaky tests; greetd launch quoting (`v0.2.1`); cleanup of unused assets/docs.
- **New features (v0.2.0/v0.2.1):** bare-metal Vulkan 1.1 default GPU renderer, touch support, clipboard history with images, Bluetooth pairing, templates for `bloodshell new`, springs and new enter/exit/motion primitives, toast stack/list/slider/scale/resize/leave animations.
- **Remaining issue in v0.2.1:** the idle-reclaim scheduling issue above can make the new memory savings look worse than v0.1.5 at a fixed 8 s sample until fonts are counted correctly and rest is not pushed out by periodic widgets.

## Results after the fork fixes

### Standard 3-run benchmark (same config, Vulkan)

| Metric | v0.1.5 | upstream v0.2.1 | fork `a5290a9` |
|---|---:|---:|---:|
| Startup to IPC ready (5 clean runs, median) | 54.1 ms | 56.2 ms | 56.9 ms |
| Idle PSS @ 8 s | 16.62 MB | 16.46 MB* | **14.44 MB** |
| Idle RSS @ 8 s | 19.98 MB | 20.11 MB* | **17.18 MB** |
| Idle CPU, 8–18 s | 0.096% | 0.479% | 0.287% |
| Peak PSS with panels | 20.87 MB | 20.52 MB | 20.39 MB |

\* Upstream v0.2.1 raw 8 s values were PSS `27.4 / 16.5 / 15.9 MB`, RSS `56.6 / 20.1 / 19.4 MB`. Fork values were PSS `16.5 / 13.2 / 14.4 MB`, RSS `18.7 / 14.5 / 17.2 MB`, with no 50+ MB spike.

### Extended single-run check (fork with all fixes)

- 8 s: **13.69 MB PSS / 15.05 MB RSS**
- 40 s: **12.91 MB PSS / 14.15 MB RSS**
- CPU 8–18 s: **0.297%**; 30–40 s: **0.207%**
- Startup in that run: 131 ms on a loaded host (clean 5-run median above is 56.9 ms).

For reference, v0.1.5 at 40 s was ~17.3 MB PSS / 21.3 MB RSS, CPU ~0.105–0.21%.

## Why the gain is smaller than upstream’s published numbers

The benchmark was not “wrong” for Tanjun Desktop, but it measures a different workload from the one used for the large upstream reductions. The main reasons:

1. **v0.1.5 already contains most of the earlier engine work.** The bare-metal Vulkan 1.1 default (`01e7ff5`) is already contained in `v0.1.1` through `v0.1.5`, along with the earlier Lua/UI/paint optimizations and lock/PAM changes. The main new performance change between `v0.1.5` and `v0.2.1` is `b7b007f` (idle reclaim / GPU GTT / hot-path reductions, released in `v0.1.6`); `v0.2.0`/`v0.2.1` are mostly features (touch, clipboard history, Bluetooth pairing, motion/springs, templates) and small fixes, not another large memory/CPU jump.
2. **Different benchmark config and therefore different reclaimable memory.** Upstream’s large memory numbers were measured on a config with a bloodshell `layer = "background"` wallpaper and 15 closed menus. That setup retained ~9 MB of CPU wallpaper pixels and ~41 MB of GPU GTT before the reclaim work. Tanjun uses an external `swaybg` wallpaper, so there is no in-process background layer to evict; the benchmark also did not measure GPU GTT through DRM `fdinfo`. The largest upstream savings are therefore absent from this setup.
3. **Tanjun’s bar updates `system.cpu`/`system.memory` every 2 seconds.** This keeps fonts, the graphics driver and swapchain/bar buffers warm and prevents the process from staying in deep rest; both old and new versions hit a higher memory floor (~13–17 MB). The upstream “real desktop config” measurement uses a much quieter tick cadence (12 s ticks), where reclaim can free more and stay there. The 2-second updates also exposed the reclaim-scheduling bug documented above.
4. **The CPU benchmark did not exercise the hot paths that were optimized.** It only measured idle CPU over a 10-second window with 0.1% jiffy resolution (1–3 ticks). The upstream CPU work targets workspace changes at 10/60 Hz, menu opening/animations, pointer movement over the bar, clipboard scrolling, config reload and multi-monitor updates. A 0.1% vs 0.3% idle figure is a handful of ticks and does not reflect those interactive workloads.
5. **Different hardware and host conditions.** Upstream numbers were recorded on an Intel Core Ultra 9 288V with Intel Arc graphics; this machine is an Intel Core i5-12450H with ADL GT2 integrated graphics. Driver memory accounting, page reclaim behavior and GPU GTT costs differ. The host also had background desktop load (Firefox/OpenCode), which added noise to startup and CPU measurements; clean 5-run startup medians were ~54–57 ms for all three builds.

To reproduce the maintainer’s headline deltas specifically, the right check would be the upstream `bench/compare.py` / `bench/mem.py` suite against `bench/config` (in-process wallpaper layer, six menus, GTT/private-memory breakdown, and the interactive CPU scenarios), not the Tanjun bar-only workload.

## Remaining work / notes

- The fork fixes eliminate the 50+ MB RSS spikes and the bimodal idle-memory behavior. Idle PSS/RSS are ~13–14 MB / ~14–17 MB on this config, better than v0.1.5.
- Idle CPU on the fork is still slightly higher than v0.1.5 in some runs (~0.2–0.3% vs ~0.1%). In profiling, each full `App.rest()` costs ~13–18 ms because it includes `Painter.rest()` and heap trimming; the remaining triggers are likely occasional reopens from non-tabular text (for example the clock text in this Tanjun config does not pass `tnum = true`, so a minute update can reopen a face and schedule another rest). Options: make minor font-reopen reclaim cheaper (close fonts only) or let configs opt clock text into the fast tabular path.
- On configs without frequent 2-second text updates, the upstream idle-reclaim optimizations should show the larger memory savings documented upstream; the Tanjun bar widget is a worst-case periodic-update workload.

## PR links

- PR #32: https://github.com/NachoOsella/bloodshell/pull/32 — `package: add vulkan-loader to the Nix runtime dependencies` (`8dc1b81`)
- PR #33: https://github.com/NachoOsella/bloodshell/pull/33 — `app: rearm idle rest only when native fonts actually open or reopen` (`dd9786c`)
- PR #34: https://github.com/NachoOsella/bloodshell/pull/34 — `text: treat the GiB suffix as fast numeric text` (`796924b`)
- Combined fork main: `abeb021/bloodshell` `a5290a9` — `Avoid delayed rest churn and include Vulkan loader on Nix`
