<div align="center">

# Hardware Monitor

**GPU, CPU, temperature, and RAM in the bar as sleek icon + figure readouts, with a first-class visual system panel.**

[![Release](https://img.shields.io/github/v/release/meviusisback/omarchy-hw-monitor)](https://github.com/meviusisback/omarchy-hw-monitor/releases)
[![License: MIT](https://img.shields.io/github/license/meviusisback/omarchy-hw-monitor)](LICENSE)
![Linux](https://img.shields.io/badge/linux-supported-1793d1)

![The system panel, anchored under the bar readout](preview.png)

*Based on [Edgar Silva's omarchy-hw-monitor](https://github.com/edgarsilva/omarchy-hw-monitor) (MIT) — continued and extended.*

</div>

## Why it exists

Checking thermals or "what is eating my RAM" should not mean opening a
terminal. The bar keeps the four numbers that matter — GPU, CPU, temperature,
memory — readable at a glance, and one click opens a full visual breakdown
without leaving the workspace. Everything stays in one screen: the glance in
the bar, the diagnosis in the panel.

## What it does

- **Four bar readouts, cycled with a right click** — sleek icon groups
  (Noctalia-style), gauges alone, gauges with temperatures, or the numbers
  spelled out as words.
- **Visual system panel on left click** — telemetry dials, 60 s CPU sparkline,
  processor details, memory breakdown, top processes, and graphics metrics,
  with full keyboard navigation.
- **Top processes by RAM or CPU** — with a Group toggle that collapses rows
  per application, and per-tab `[domain]` hints for Chromium-family browsers
  when grouping is off (a hint, not evidence — see [How it works](#how-it-works)).
- **Warn/critical coloring** — numbers, glyphs, and gauges warm toward the
  theme's urgent colour at configurable load and temperature thresholds, and
  the hot end is measured against the surface the mark sits on, so it stays
  legible on a clear bar over a pale wallpaper instead of fading into it. At
  the threshold the state is also carried by a shape (a rule under the glyph,
  an underline under the figure), so it survives a hot colour that collides.
- **Per-widget settings** — readout mode, formats, icons, thresholds, and
  which screens to draw on, all without touching code.

### The four bar readouts

**`icons`** *(default)* — GPU load, CPU load, CPU temperature with thermometer
icon, and RAM (e.g. `0% 34% 46°C 11/23G`), ~150px.

**`compact`** — a glyph and a gauge per component, ~80px. The gauge fills from
the bottom and warms toward the theme's urgent colour as load climbs, so the
machine's state is readable without reading a digit.

![compact](preview-compact.png)

**`full`** — the same, plus CPU and GPU temperature, ~106px. Memory has no
temperature sensor, so its gauge is the whole readout.

![full](preview-full.png)

**`labels`** — the Waybar hardware group, tightened: no glyph, no gauge, each
label welded to its figure, ~230px.

![labels](preview-labels.png)

## Install

```sh
omarchy plugin add https://github.com/meviusisback/omarchy-hw-monitor.git --enable
```

Then place it where you want it and restart the shell:

```sh
omarchy bar move meviusisback.hw-monitor --section right --after omarchy.tray
omarchy restart shell
```

Nothing to configure — it finds this machine's sensors on its own.

## Usage

- **Left click** — opens the built-in visual system telemetry panel anchored to
  the widget (or runs `clickCommand` if configured).
- **Right click** — cycles `icons` → `compact` → `full` → `labels`, and
  remembers it.
- **Middle click** — resamples immediately.
- **Hover** — says what the clicks do. The full breakdown is a `status` call
  away (see below).

### The system panel

Clicking the widget opens an Omarchy keyboard-driven popup panel anchored to
the bar:

- **Hero summary & Unit Toggle** — core/thread count, GPU summary, and a live
  toggle between **°C** and **°F** at the top right.
- **Telemetry dials** — 270° circular gauges with live figures for CPU load &
  temp, RAM usage, and GPU load & temp with dynamic temperature coloring.
- **60s CPU load sparkline** — live history trend buffer sampled while open
  (zero background cost when closed).
- **Processor details** — full CPU model name (without cutoff), load, clock
  frequency, dynamic temperature color, and 1m/5m/15m load average meters.
- **Memory breakdown** — used/total visual meter, available, cache, and
  swap usage.
- **Top processes** — the top processes sorted by RAM or CPU (switch in the
  header), with share and CPU% per process, blue ramp bars toward the theme
  accent. The Group toggle collapses them per application (systemd scope, name
  fallback) with counts and sums. With grouping off, Chromium-family browsers
  are disambiguated by role (`[main]`, `[gpu]`, `[ext]`, `[zygote]`…) or by the
  tab's domain (`brave [mail.google.com]`). That domain has two sources: for an
  app window it is the URL on the command line (a PWA launched with only an app
  id shows `[app]`); otherwise it is the most frequent host found in the
  renderer's own memory, when the kernel lets the shell attach to that process
  — with no minimum count, since one sighting already makes a host a candidate,
  and every sighting counts once, so whichever appears most often wins among
  the hosts that are not on the built-in CDN and asset ignore list. Treat it as
  a hint, not as evidence: the page decides what its renderer holds, so a site
  can make its row read as a different domain. The row reads `[tab]` when the
  attach is refused, when nothing was found, or when what was found is not a
  plain domain name (a single-label intranet name, an IPv6 literal, a
  percent-encoded host). An app window whose URL is not a plain domain shows its
  role tag instead. Firefox tabs stay plain. Sampled only while the panel is
  open (zero cost while closed).
- **Graphics metrics** — full GPU card name, load, dynamic temperature color,
  VRAM meter, power draw (W), fan RPM, and clock speeds.
- **Keyboard navigation** — `Escape` to close, `Tab`/`Shift+Tab` to switch
  panels, `r` to resample, `c`/`f` to toggle °C/°F.

### IPC

Call methods through `omarchy-shell`:

```sh
# Open the system telemetry popup
omarchy-shell meviusisback.hw-monitor open

# Close the system panel
omarchy-shell meviusisback.hw-monitor close

# Toggle the system panel popup
omarchy-shell meviusisback.hw-monitor toggle

# Toggle Celsius / Fahrenheit
omarchy-shell meviusisback.hw-monitor toggleFahrenheit

# Cycle the display mode
omarchy-shell meviusisback.hw-monitor cycleMode

# Force an immediate resample
omarchy-shell meviusisback.hw-monitor refresh

# Dump the full multi-line telemetry breakdown
omarchy-shell meviusisback.hw-monitor status
```

## Requirements

- A Nerd Font for the glyphs, which Omarchy already ships
- `pciutils` (`lspci`) — optional, only to name the GPU card in the panel
- `nvidia-smi` — only for NVIDIA cards, installed with the driver
- `python3` (`/usr/bin/python3`) — only for the top-processes panel section;
  the section shows a fallback message when absent
- a writable runtime directory (`/run/user/<uid>`) — only for the
  top-processes cache; without one the cache is skipped
- a kernel that lets the shell attach to the browser's renderer — only for the
  `[domain]` hints; otherwise rows read `[tab]` instead

No pip packages, no daemon, no elevated privileges. Data sources: `/proc` and
`/sys` via `FileView`, the optional helpers above, `proc_top.py` reading
`/proc/<pid>/mem` for the browser hints — and `clickCommand`, which runs an
arbitrary user-configured shell command on left click when set (empty by
default, which opens the built-in panel instead).

## Settings

Settings are read from this widget's entry in `~/.config/omarchy/shell.json`:

```json
{
  "id": "meviusisback.hw-monitor",
  "mode": "icons",
  "refreshIntervalSec": 2,
  "showRam": true,
  "showCpu": true,
  "showGpu": true,
  "ramFormat": "used/total",
  "tempFormat": "degree",
  "fahrenheit": false,
  "warnPercent": 70,
  "criticalPercent": 90,
  "warnTempC": 75,
  "criticalTempC": 90
}
```

Or set dynamically from the command line:

```sh
omarchy bar set meviusisback.hw-monitor mode full
omarchy bar set meviusisback.hw-monitor fahrenheit true --json
```

| Key | Type | Default | Description |
|---|---|---|---|
| `mode` | string | `"icons"` | `"icons"`, `"compact"`, `"full"`, or `"labels"`. Right-clicking cycles them. |
| `itemsOrder` | array/string | `"gpu,cpu,cpu-temp,ram"` | Sequence of telemetry items in the top bar (`"gpu,cpu,cpu-temp,ram"` or `"gpu,cpu,cpu-temp,gpu-temp,ram"`). |
| `showGpu` | bool | `true` | Show GPU load (hidden automatically if no card reports load or VRAM; such a card shows its temperature in the panel, and in the bar through `showGpuTemp`). |
| `showCpu` | bool | `true` | Show CPU load. |
| `showCpuTemp` | bool | `true` | Show CPU temperature with thermometer icon. |
| `showGpuTemp` | bool | `false` | Show GPU temperature in the bar. |
| `showRam` | bool | `true` | Show memory / RAM usage. |
| `showTopProcs` | bool | `true` | Show the top-processes section in the system panel. Set it to `false` to disable process sampling entirely — not just hide the rows: no `/proc` scan, browser hint scan, or cache write happens while the section is hidden, even with the panel open. |
| `topProcCount` | int | `6` | How many rows to list (3–12, sorted by the active metric). |
| `topProcSort` | enum | `ram` | Sort top processes by `ram` or `cpu` (switchable in the panel header). |
| `topProcGroup` | bool | `true` | Collapse processes by application (systemd scope, name fallback) with counts and summed figures. |
| `ramFormat` | string | `"used/total"` | `"used/total"` (`12/23G`), `"used"` (`12.3G`), `"percent"` (`52%`), `"free"` (`11.1G`), or `"available"` (`11.1G`). |
| `tempFormat` | string | `"degree-unit"` | `"degree-unit"` (`45°C`), `"degree"` (`45°`), `"unit"` (`45C`), `"unit-lower"` (`45c`), or `"bare"` (`45`). |
| `fahrenheit` | bool | `false` | Temperatures in °F instead of °C. |
| `percentPad` | string | `"none"` | `"none"`, `"zero"`, `"lead"`, or `"trail"`. Figure cells always reserve their slot width, so neighbours stay put in every mode. |
| `showGauges` | bool | mode-dependent | Show vertical capsule gauges. Manifest default `true`; entries without the key fall back to on in `compact`/`full`, off in `icons`/`labels`. |
| `showValues` | bool | `false` | Put percentages back on the row beside each gauge in `compact`/`full` modes. (`icons` and `labels` always show them). |
| `showClocks` | bool | `false` | Show CPU and GPU clock speeds in GHz. |
| `gpuIcon` | string | `"󰾲"` | Glyph marking the GPU figure. |
| `cpuIcon` | string | `""` | Glyph marking the CPU figure. |
| `tempIcon` | string | `""` | Glyph marking the CPU temperature figure. |
| `gpuTempIcon` | string | `"󰔏"` | Glyph marking the GPU temperature figure. |
| `ramIcon` | string | `""` | Glyph marking the RAM figure. |
| `clockIcon` | string | `"󰓅"` | Glyph marking the clock figure. Empty draws the number alone. |
| `iconSize` | int | `0` | Overall scale in pixels. `0` follows the bar's icon font. |
| `padOpacity` | number | `0.3` | Opacity of the padded percentage background (0-1). |
| `gpuIconRotation` | int | `0` | Rotate the GPU glyph (0, 90, 180, 270). |
| `cpuIconRotation` | int | `0` | Rotate the CPU glyph (0, 90, 180, 270). |
| `tempIconRotation` | int | `0` | Rotate the temperature glyph (0, 90, 180, 270). |
| `ramIconRotation` | int | `0` | Rotate the memory glyph (0, 90, 180, 270). |
| `refreshIntervalSec` | int | `2` | Seconds between samples. `1` is as fast as `FileView` makes sense; `5` is plenty for a background bar. |
| `gpu` | string | `"auto"` | `"auto"` prefers the card driving connected displays, then a card reporting load; `"busiest"` follows the NVIDIA card with the highest load; otherwise an index (`0`, `1`) or name substring. |
| `warnPercent` | int | `70` | Load threshold where numbers and glyphs warm toward the urgent colour. |
| `criticalPercent` | int | `90` | Load threshold where the gauge glows, the colour reaches the hot end, and the rule/underline appears. |
| `warnTempC` | int | `75` | Temperature threshold (°C) where figures warm toward urgent. |
| `criticalTempC` | int | `90` | Temperature threshold (°C) where temperature reaches the hot end and is underlined. |
| `clickCommand` | string | `""` | Shell command run on left click via `bash -lc` as you, unsandboxed. Empty opens the built-in system panel popup. Only set it from a source you trust: whatever can write this widget's settings can run code on your next click. |
| `monitors` | array/string | `[]` | Connector names to draw on (e.g. `["DP-1"]`). Empty draws on all screens. |

## Legibility of the hot end

A reading is drawn in the bar's ink and warms toward the theme's urgent colour
as it climbs. The urgent colour is chosen by the theme against the theme's
**background**; the mark is painted on whatever the bar actually shows. Those
are not the same surface:

- an opaque bar paints `[bar] background` from `shell.toml`;
- a clear bar (`omarchy bar background none`) paints the **wallpaper**, which
  QML cannot read. The shell hands such a bar `barForeground`, an ink it picked
  to read on that wallpaper, and that ink is the only proof of what legible
  means there.

So the hot end is measured per surface at runtime (`Model.legibleHot`): if the
theme's urgent clears WCAG AA for large text and graphical marks (3:1) on that
surface it is used untouched, and if it does not it is mixed toward the ink —
the colour already proven to read there — until it does. On a clear bar, where
no surface colour exists to measure, the hot end is instead kept on the ink's
side of the luminance scale (`Model.onInkSide`): equal luminance is equal
contrast on whatever colour is behind the bar. Nothing is hard-coded and no
palette role is invented; a theme whose urgent already reads is unchanged.

The panel does the same against its own card (`popups.background`), and takes
the theme colour that reads best on that card, so a theme that inks a light bar
dark does not black out the panel it opens.

At the threshold the reading no longer relies on colour alone: a rule under the
glyph and an underline under the figure carry the state as shapes.

## How it works

Bar sampling reads `/proc` and `/sys` inside the shell process via `FileView` —
no polling script on a timer for that. Two documented helpers do fork:
`nvidia-smi` on the sample interval (NVIDIA cards only — they expose no sysfs
telemetry) and `proc_top.py` up to every 3 s, but only while the system panel
is open **and** the top-processes section is visible (`showTopProcs: true`).
Hiding the section also cancels an in-flight sample, so it cannot write the
browser cache after the fact. The same cancellation covers the other ways a
sampling authorization is revoked while a helper is mid-run: closing the
panel and turning the Group toggle back on both bump the sample's generation
token, so the worker is killed and a result that still slips through is
discarded — it never reaches the panel model, and the domain it recovered is
never persisted (the worker keeps labels in memory for one sample and writes
none of them to disk). Revocation also clears what earlier samples already
recovered: the panel rows go empty and the cache file is deleted, so no
recovered domain survives on screen or on disk. During discovery, `hw-probe`
bounds its own `nvidia-smi` child with a 5 s kill-after-1 s `timeout` (under
the widget's 8 s watchdog), so a hung discovery subprocess cannot outlive the
probe.

| | Source | Shown |
|---|---|---|
| Memory | `/proc/meminfo` | used against total, measured with `MemAvailable` so reclaimable page cache is not counted as used |
| CPU load | `/proc/stat` | jiffie deltas between samples, `iowait` counted as idle — the same arithmetic `top` and `btop` use |
| CPU clock | `/proc/cpuinfo` | mean across every thread |
| CPU temperature | `hwmon`, thermal zones on Apple Silicon | die/package sensor, picked by scoring (`k10temp` `Tdie`/`Tctl`, `coretemp` `Package id 0`, `zenpower`, Apple `SMC TCMb`/`cpu-die-thermal`/`macsmc_soc_die`, ARM SoC, ThinkPad, Apple `cpu-p*-thermal`, then `acpitz`) |
| GPU | the card's own `sysfs` | load, edge temperature, VRAM (an integrated amdgpu also shows its shared system memory: dedicated carve-out plus GTT), board power, fan, core clock. Apple Silicon has no such files: temperature only, from a `gpu*-thermal` zone, and a Mac with no such zone shows no GPU at all. While the GPU is powered down its sensors read about 0, so the last real reading is held for 10 s, then shown as unknown |
| Load average | `/proc/loadavg` | 1/5/15 minute |
| Browser tab hints | `/proc/<pid>/mem` of Chromium-family processes | read-only, and only for the processes the kernel lets the shell attach to. Never touched while the top-processes section is hidden. With the Group toggle off, the most frequent host in the renderer's memory becomes the `[domain]` tag, and rows read `[tab]` when the attach is refused or nothing was found |

An NVIDIA card is the exception: it reports none of this through sysfs, so it
is polled through `nvidia-smi` on the same interval.

Shared system memory is counted only for a card `hw-probe` can prove is an
APU — the CPU package names integrated Radeon graphics, the card reports no
VRAM vendor, and it is the only vendor-less amdgpu card in the tree. Every
other card is treated as discrete, which under-reports a share rather than
inflating a card with system RAM it does not own (`hw-probe`'s head comment has
the full reasoning). If your machine is classified the wrong way, set
`HW_PROBE_GPU_MEMORY=integrated` or `=discrete` in the shell's environment.

With several cards installed, `gpu: "auto"` (the default) shows the card
driving the most connected displays — so on a hybrid desktop with a headless
iGPU and a discrete card behind the monitors, the readings follow the card you
are actually looking at. When no card drives a display (or the counts tie),
the probe order wins: a card reporting load sorts ahead of one that only
reports temperature. An explicit index (`0`, `1`) or name substring always
overrides this. NVIDIA cards are matched to their DRM card by PCI bus id
(tolerant of `nvidia-smi`'s 8-digit domain padding), so a display-driving RTX
is preferred over a load-reporting headless iGPU.
Connected Intel cards (`i915` and `xe`) have no load file either — a headless
Intel card is skipped outright, since sampling it would keep it awake. Their
load is derived from the render GT's RC6 idle counter
(`gt/gt0/rc6_residency_ms` on i915, `tile0/gt0/gtidle/idle_residency_ms` on
xe): the share of each interval the GT was not idle. That is how busy the GT
was kept, not `intel_gpu_top`'s per-engine figure, which needs perf and
therefore root. The clock comes from the driver's actual-frequency file. A GT
that has runtime-suspended reads as idle without being touched, since reading
its counters would wake it; its clock, temperature, power and fan read as
dashes until it resumes. GPU temperature is the card's own hwmon sensor when
the driver exposes one, otherwise a dash. In probe order, idle-derived Intel
cards sort last — after NVIDIA and after temperature-only cards — so on a
tie they never win `auto` over a card with a direct load counter.

`gpu: "busiest"` follows the NVIDIA card with the highest load and switches
only when another card is at least 10 points busier, so two cards under similar
load do not make the bar flip every sample.

Sensor paths are found once, at load, by [`hw-probe`](hw-probe) — a small shell
script, because working out *which* files a machine exposes means globbing
`hwmon` and `/sys/class/thermal/thermal_zone*` and matching their labels and
types, and every vendor names its sensors differently.
After that the resolved sysfs/`/proc` paths need no fork on a timer the way a
Waybar custom module does: the widget reads them directly with `FileView`, which
is what makes a two-second interval reasonable for something that runs for the
life of your session.

`blockAllReads` is set on those views deliberately. Without it `reload()` is
asynchronous and `text()` returns the *previous* tick's contents, so every
readout lags a full interval. These are kernel-generated files of a few KB, so
a blocking read never stalls the UI.

Run the probe yourself to see what it found:

```sh
~/.config/omarchy/plugins/meviusisback.hw-monitor/hw-probe | jq
```

A sensor missing from that output is one this machine does not expose, and the
widget renders a dash rather than a zero that looks like real data.

`proc_top.py` keeps one small state file in its own run-directory subfolder:
`/run/user/<uid>/hw-monitor/hw_monitor_browser_cache.json` (0600; **on a
default setup that is tmpfs**, cleared on logout — the widget uses whatever
`$XDG_RUNTIME_DIR` points at and does not check the filesystem type, so a
runtime dir you have moved to disk keeps the file). It holds only the
previous CPU snapshot and a version marker — **never the labels**. Tab
labels are a domain read out of a renderer's memory; they live in the
worker's memory for the length of one sample and die with the process, so
nothing a revoked sample recovered can outlive it on disk. The snapshot is
what makes a poll cost 20–40 ms instead of re-scanning `/proc` twice.

Versions 1.7.2 and earlier wrote that cache at the runtime root. On startup,
1.7.4 runs one idempotent `proc_top.py --purge-cache --legacy` pass that
removes only that old fixed-name file (verified as a regular file owned by
you). It does not start a process sample or a probe, and it does not need
Group on or the panel open; a second startup finds nothing and reports it.
Revoking the sampling — closing the panel, turning Group back on, switching
the sort, hiding the section — deletes the current cache outright (along
with any temp file a killed worker left in the plugin's own state dir); the
next authorized sample rebuilds it. The purge never prefix-matches the
shared runtime root, so a file outside `hw-monitor/` is untouched. Without a
writable runtime directory the cache and the purge are skipped with a
message rather than writing elsewhere. Deleting the file at any time is
safe — the next poll rebuilds it.

## Removal

```sh
omarchy plugin remove meviusisback.hw-monitor
```

That drops it from the bar and deletes the plugin. Per-widget settings live in
the shell's own config (`~/.config/omarchy/shell.json`) and are left for the
shell to prune — remove the widget's entry there if you want a clean slate. The
process-list cache at `/run/user/<uid>/hw-monitor/hw_monitor_browser_cache.json`
is on tmpfs on a default setup and disappears at logout; delete it by hand if you
want it gone sooner, together with any `.hw_monitor_cache.*.tmp` left beside it
by a killed poll. An upgraded 1.7.2 install also has the old
`/run/user/<uid>/hw_monitor_browser_cache.json` at the runtime root; 1.7.4
removes it on the next startup.

## License

MIT — see [LICENSE](LICENSE). Original work by Edgar Silva; continued and
extended by meviusisback.

## Credits

Based on [Edgar Silva's omarchy-hw-monitor](https://github.com/edgarsilva/omarchy-hw-monitor)
(MIT). This fork continues the plugin — the original repository has been
inactive since August 2026 — with the Noctalia-style readout, the visual
system panel, and per-widget settings. The original MIT license is preserved;
copyright lines in [LICENSE](LICENSE) reflect both authors.
