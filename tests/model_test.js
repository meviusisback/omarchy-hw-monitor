#!/usr/bin/env node

const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const vm = require("node:vm")

const root = path.resolve(__dirname, "..")
const source = fs.readFileSync(path.join(root, "Model.js"), "utf8")
  .replace(/^\.pragma library\s*/, "")
vm.runInThisContext(source, { filename: "Model.js" })

const headlessAmd = { kind: "amdgpu", card: "card0", connectedOutputs: 0 }
const displayNvidia = { kind: "nvidia", card: "card1", connectedOutputs: 3 }

assert.equal(pickGpu([headlessAmd, displayNvidia], "auto"), displayNvidia)
assert.equal(pickGpu([headlessAmd, displayNvidia], ""), displayNvidia)
assert.equal(pickGpu([headlessAmd, displayNvidia], "0"), headlessAmd)
assert.equal(pickGpu([headlessAmd, displayNvidia], "amd"), headlessAmd)

const first = { card: "card0", connectedOutputs: 1 }
const tied = { card: "card1", connectedOutputs: 1 }
assert.equal(pickGpu([first, tied], "auto"), first)
delete first.connectedOutputs
delete tied.connectedOutputs
assert.equal(pickGpu([first, tied], "auto"), first)

const parsed = parseProbe(JSON.stringify({
  cpu: {},
  gpus: [{ kind: "nvidia", connectedOutputs: 3 }]
}))
assert.equal(parsed.gpus[0].connectedOutputs, 3)

// Shared-memory (GTT) paths from hw-probe must survive parseProbe's allow-list.
const apu = parseProbe(JSON.stringify({
  cpu: {},
  gpus: [{ kind: "amdgpu", card: "card1",
           vramTotalPath: "/sys/class/drm/card1/device/mem_info_vram_total",
           gttUsedPath: "/sys/class/drm/card1/device/mem_info_gtt_used",
           gttTotalPath: "/sys/class/drm/card1/device/mem_info_gtt_total" }]
}))
assert.equal(apu.gpus[0].gttUsedPath, "/sys/class/drm/card1/device/mem_info_gtt_used")
assert.equal(apu.gpus[0].gttTotalPath, "/sys/class/drm/card1/device/mem_info_gtt_total")

const nvidia0 = { kind: "nvidia", card: "card1", index: 0, connectedOutputs: 3 }
const nvidia1 = { kind: "nvidia", card: "card2", index: 1, connectedOutputs: 1 }
assert.equal(pickGpu([nvidia0, nvidia1], "busiest", 1), nvidia1)
assert.equal(pickGpu([nvidia0, nvidia1], "busiest", 0), nvidia0)
assert.equal(pickGpu([nvidia0, nvidia1], "busiest", 99), nvidia0)

const quiet = { busy: 40 }
const busy = { busy: 45 }
assert.equal(busiestNvidia([quiet, busy], 0, 10), 0)
assert.equal(busiestNvidia([quiet, busy], 0, 3), 1)
assert.equal(busiestNvidia([null, busy], 0, 10), 1)
assert.equal(busiestNvidia([], 0, 10), 0)

const samples = parseNvidiaAll("50, 60, 1024, 8192, 120\n\n70, 65, 2048, 8192, 150\n")
assert.equal(samples.length, 3)
assert.equal(samples[0].busy, 50)
assert.equal(samples[1], null)
assert.equal(samples[2].busy, 70)
const intel = parseProbe(JSON.stringify({
  cpu: {},
  gpus: [{
    kind: "i915", name: "Iris Xe", card: "card0",
    idlePath: "/sys/class/drm/card0/gt/gt0/rc6_residency_ms",
    clockMhzPath: "/sys/class/drm/card0/gt/gt0/rps_act_freq_mhz",
    pmStatusPath: "/sys/class/drm/card0/device/power/runtime_status"
  }]
}))
assert.equal(intel.gpus[0].idlePath, "/sys/class/drm/card0/gt/gt0/rc6_residency_ms")
assert.equal(intel.gpus[0].clockMhzPath, "/sys/class/drm/card0/gt/gt0/rps_act_freq_mhz")
assert.equal(intel.gpus[0].pmStatusPath, "/sys/class/drm/card0/device/power/runtime_status")

const evil = parseProbe(JSON.stringify({
  cpu: {},
  gpus: [{ kind: "i915", idlePath: "/etc/passwd" }, { kind: "i915", idlePath: "/sys/../etc/x" }]
}))
assert.equal(evil.gpus[0].idlePath, undefined)
assert.equal(evil.gpus[1].idlePath, undefined)

assert.equal(gpuBusyFromIdle(null, { idleMs: 1, atMs: 1000 }), -1)
assert.equal(gpuBusyFromIdle({ idleMs: 0, atMs: 0 }, { idleMs: 1500, atMs: 2000 }), 25)
assert.equal(gpuBusyFromIdle({ idleMs: 5000, atMs: 0 }, { idleMs: 100, atMs: 2000 }), -1)
assert.equal(gpuBusyFromIdle({ idleMs: 0, atMs: 0 }, { idleMs: 2500, atMs: 2000 }), 0)
assert.equal(gpuBusyFromIdle({ idleMs: 0, atMs: 1000 }, { idleMs: 0, atMs: 1000 }), -1)
// Sub-resolution window: same-tick resample must not divide into 0/100%.
assert.equal(gpuBusyFromIdle({ idleMs: 100, atMs: 0 }, { idleMs: 100, atMs: 1 }, 5000), -1)
assert.equal(gpuBusyFromIdle({ idleMs: 100, atMs: 0 }, { idleMs: 101, atMs: 2 }, 5000), -1)
assert.equal(gpuBusyFromIdle({ idleMs: 0, atMs: 0 }, { idleMs: 250, atMs: 1000 }, 5000), 75)
// Suspend/resume: counter frozen, wall jumped — must re-baseline, not print 100%.
assert.equal(gpuBusyFromIdle({ idleMs: 5000, atMs: 0 }, { idleMs: 5000, atMs: 3600000 }, 5000), -1)
assert.equal(gpuBusyFromIdle({ idleMs: 0, atMs: 0 }, { idleMs: 1500, atMs: 2000 }, 5000), 25)

// Apple GPU powered down reads ~0: hold the last real reading within the window, then unknown.
assert.equal(steadyGpuTemp("asahi", 2.2, -1, 0, 1000), -1)
assert.equal(steadyGpuTemp("asahi", 2.2, 53.9, 1000, 1000 + gpuTempHoldMs), 53.9)
assert.equal(steadyGpuTemp("asahi", 2.2, 53.9, 1000, 1001 + gpuTempHoldMs), -1)
assert.equal(steadyGpuTemp("asahi", 48, 53.9, 1000, 99999), 48)
assert.equal(steadyGpuTemp("amdgpu", 2.2, 53.9, 1000, 1000), 2.2)

// Integrated GPU: carve-out and shared GTT add up; discrete (gtt -1) is untouched.
const GIB = 1073741824
assert.deepEqual(gpuMemory(2 * GIB, 2 * GIB, 28 * GIB, 52 * GIB), { usedBytes: 30 * GIB, totalBytes: 54 * GIB })
assert.deepEqual(gpuMemory(2 * GIB, 2 * GIB, 60 * GIB, 52 * GIB), { usedBytes: 54 * GIB, totalBytes: 54 * GIB })
assert.deepEqual(gpuMemory(2 * GIB, 2 * GIB, -1, 52 * GIB), { usedBytes: 2 * GIB, totalBytes: 54 * GIB })
assert.deepEqual(gpuMemory(6 * GIB, 8 * GIB, -1, -1), { usedBytes: 6 * GIB, totalBytes: 8 * GIB })
assert.deepEqual(gpuMemory(-1, -1, 5 * GIB, 8 * GIB), { usedBytes: -1, totalBytes: -1 })

// The Shared line is the same figure in the bar tooltip and in the panel, and
// unknown usage (-1) is a dash, never a zero: "0 / 15G" would be a reading.
assert.equal(formatSharedMemory(1.5 * GIB, 15.4 * GIB), "1.5 / 15G")
assert.equal(formatSharedMemory(-1, 15.4 * GIB), "– / 15G")
assert.equal(formatSharedMemory(0, 15.4 * GIB), "0 / 15G")
assert.equal(formatSharedMemory(-1, -1), "– / –G")

console.log("model tests passed")

// installedBytes from hw-probe must survive parseProbe; junk is dropped.
assert.equal(parseProbe(JSON.stringify({ cpu: {}, gpus: [], memory: { installedBytes: 68719476736 } })).installedRamBytes, 68719476736)
assert.equal(parseProbe(JSON.stringify({ cpu: {}, gpus: [] })).installedRamBytes, 0)
assert.equal(parseProbe(JSON.stringify({ cpu: {}, gpus: [], memory: { installedBytes: "x" } })).installedRamBytes, 0)
assert.equal(parseProbe("").installedRamBytes, 0)

// ramBreakdown: this laptop (64 GiB installed, MemTotal 61 GiB, 2 GiB carve-out, 28 GiB GTT in use).
const GiB = 1024 * 1024 * 1024
const aptMem = parseMemory("MemTotal: " + 61 * 1024 * 1024 + " kB\nMemAvailable: " + 11 * 1024 * 1024 + " kB\n")
const apuRam = ramBreakdown(aptMem, 64 * GiB, 2 * GiB, 28 * GiB, 52 * GiB, true)
assert.equal(apuRam.shared, true)
assert.equal(apuRam.totalKib, 64 * 1024 * 1024)
assert.equal(apuRam.usedKib, 53 * 1024 * 1024)
assert.equal(apuRam.gpuKib, 30 * 1024 * 1024)
assert.equal(apuRam.cpuKib, 23 * 1024 * 1024)
assert.equal(apuRam.cpuKib + apuRam.gpuKib, apuRam.usedKib)
assert.ok(Math.abs(apuRam.percent - 100 * 53 / 64) < 1e-9)
// ramView is the one source of truth for RAM, so it carries the "available"
// figure the bar's free/available formats print.
assert.equal(apuRam.availableKib, aptMem.availableKib)
// The shared window is clamped the way gpuMemory clamps it: usage cannot
// exceed the window, or the GPU share would beat the "Shared" figure shown
// beside it (60 GiB reported in a 52 GiB window is 52 GiB). Used memory is
// roomy here so the window clamp, not the used-memory clamp, is what is
// measured: 2 GiB carve-out + 52 GiB window = 54 GiB, not 2 + 60.
const roomyMem = parseMemory("MemTotal: " + 61 * 1024 * 1024 + " kB\nMemAvailable: " + 5 * 1024 * 1024 + " kB\n")
const overGtt = ramBreakdown(roomyMem, 64 * GiB, 2 * GiB, 60 * GiB, 52 * GiB, true)
assert.equal(overGtt.usedKib, 59 * 1024 * 1024)
assert.equal(overGtt.gpuKib, 54 * 1024 * 1024)
// Unknown usage (-1) contributes the carve-out only, never a negative.
const unknownGtt = ramBreakdown(aptMem, 64 * GiB, 2 * GiB, -1, 52 * GiB, true)
assert.equal(unknownGtt.gpuKib, 2 * 1024 * 1024)
// No window at all (-1 total): nothing shared to charge, carve-out only.
const noWindow = ramBreakdown(aptMem, 64 * GiB, 2 * GiB, 5 * GiB, -1, true)
assert.equal(noWindow.gpuKib, 2 * 1024 * 1024)
// GPU share larger than used memory is clamped: nothing negative.
const clamped = ramBreakdown(aptMem, 64 * GiB, 2 * GiB, 60 * GiB, 52 * GiB, true)
assert.equal(clamped.cpuKib, 0)
assert.equal(clamped.gpuKib, clamped.usedKib)
// Missing installed RAM falls back to MemTotal.
const noDmi = ramBreakdown(aptMem, 0, 2 * GiB, 28 * GiB, 52 * GiB, true)
assert.equal(noDmi.totalKib, 61 * 1024 * 1024)
assert.equal(noDmi.usedKib, 50 * 1024 * 1024)
// Discrete GPU / no shared memory: exactly /proc/meminfo, installed RAM ignored.
const discrete = ramBreakdown(aptMem, 64 * GiB, 8 * GiB, -1, -1, false)
assert.equal(discrete.shared, false)
assert.equal(discrete.totalKib, aptMem.totalKib)
assert.equal(discrete.usedKib, aptMem.usedKib)
assert.equal(discrete.availableKib, aptMem.availableKib)
assert.equal(discrete.percent, aptMem.percent)
assert.equal(ramBreakdown(null, 0, 0, 0, 0, true), null)

// splitForDisplay: displayed CPU + GPU always equal displayed used, exactly.
{
  const num = (t) => parseFloat(t)
  let n = 0
  const check = (used, gpu) => {
    n++
    const r = splitForDisplay(used, gpu)
    const tenths = used < 10
    const step = tenths ? 0.1 : 1
    const scale = tenths ? 10 : 1
    assert.equal(Math.round(num(r.cpu) * scale) + Math.round(num(r.gpu) * scale), Math.round(num(r.used) * scale), `${used}/${gpu}`)
    const g = Math.min(used, gpu)
    assert.ok(Math.abs(num(r.used) - used) <= step / 2 + 1e-9, `used ${used}`)
    assert.ok(Math.abs(num(r.gpu) - g) <= step + 1e-9, `gpu ${used}/${gpu}`)
    assert.ok(Math.abs(num(r.cpu) - (used - g)) <= step + 1e-9, `cpu ${used}/${gpu}`)
    assert.ok(num(r.cpu) >= 0 && num(r.gpu) >= 0)
    assert.equal(r.cpu.includes("."), tenths)
    assert.equal(r.gpu.includes("."), tenths)
    assert.equal(r.used.includes("."), tenths)
  }
  // used 0..128G in 0.01G steps; GPU every 0.01G up to 12G, then every 0.37G, always through used+0.5G
  for (let u = 0; u <= 12800; u++) {
    const gStep = u <= 1300 ? 1 : 37
    for (let g = 0; g <= u + 50; g += gStep) check(u / 100, g / 100)
    check(u / 100, u / 100)
  }
  // full 0.01G resolution for GPU over the whole 0..128G range for a spread of used values
  for (let u = 0; u <= 12800; u += 97) for (let g = 0; g <= 12800; g++) check(u / 100, g / 100)
  console.log("splitForDisplay sweep cases:", n)
  assert.ok(n > 1000000)
  assert.deepEqual(splitForDisplay(9.6, 4.6), { used: "9.6", cpu: "5.0", gpu: "4.6" })
  assert.deepEqual(splitForDisplay(55, 30.4), { used: "55", cpu: "25", gpu: "30" })
  assert.deepEqual(splitForDisplay(55.4, 30.5), { used: "55", cpu: "24", gpu: "31" })
  assert.deepEqual(splitForDisplay(9.96, 4.04), { used: "10.0", cpu: "6.0", gpu: "4.0" })
  assert.deepEqual(splitForDisplay(20, 30), { used: "20", cpu: "0", gpu: "20" })
  assert.deepEqual(splitForDisplay(0, 0), { used: "0.0", cpu: "0.0", gpu: "0.0" })
  assert.deepEqual(splitForDisplay(12, 0), { used: "12", cpu: "12", gpu: "0" })
}

// ---------------------------------------------------------------- legibility
// The hot end of a severity ramp is measured on the surface it is painted on.
// frost is the reported case: the theme's own urgent against the wallpaper its
// clear bar shows, and against its own dark bar.
{
  const rgb = (hex) => ({
    r: parseInt(hex.slice(1, 3), 16) / 255,
    g: parseInt(hex.slice(3, 5), 16) / 255,
    b: parseInt(hex.slice(5, 7), 16) / 255,
    a: 1
  })

  assert.equal(Math.round(contrastRatio(rgb("#000000"), rgb("#ffffff"))), 21)
  assert.equal(contrastRatio(rgb("#8a9bab"), rgb("#8a9bab")), 1)

  const frostInk = rgb("#0a0f1c")       // barForeground on frost's clear bar
  const frostText = rgb("#d4d5d9")      // frost foreground: its opaque bar ink
  const frostUrgent = rgb("#869aac")    // bar.urgent -> frost red
  const frostBar = rgb("#0a0f1c")       // frost's opaque bar surface
  const frostPaper = rgb("#8a9bab")     // backgrounds/3.jpg, the reported surface

  // The defect: the hot end lands on the surface it is drawn on.
  assert.ok(contrastRatio(frostUrgent, frostPaper) < 1.1)
  // ... while the same colour reads perfectly on the theme's own dark bar,
  // which is why it went unnoticed.
  assert.ok(contrastRatio(frostUrgent, frostBar) > 6)

  // An opaque surface: left alone where it reads, derived only where it does not.
  assert.equal(legibleHot(frostUrgent, frostText, frostBar, 3), frostUrgent)
  const onPaper = legibleHot(frostUrgent, frostInk, frostPaper, 3)
  assert.ok(contrastRatio(onPaper, frostPaper) >= 3)
  // Only as far as it must: the previous step is still short of the floor.
  assert.ok(contrastRatio(legibleHot(frostUrgent, frostInk, frostPaper, 3.0001), frostPaper) >= 3)
  assert.ok(contrastRatio(mixColor(frostUrgent, frostInk, 0.01), frostPaper) < 3)

  // A clear bar's surface cannot be read, so the hot end keeps the ink's side of
  // the scale: no closer to the paper than the ink, hence no less legible.
  const anchored = onInkSide(frostUrgent, frostInk, true)
  assert.ok(luminance(anchored) <= luminance(frostInk) + 1e-9)
  assert.ok(contrastRatio(anchored, frostPaper) >= contrastRatio(frostInk, frostPaper) - 0.01)
  // A hot end already on the ink's side of the scale is never touched: it comes
  // back as the very object it was given.
  const white = rgb("#ffffff")
  const nearBlack = rgb("#02040a")
  assert.equal(onInkSide(white, frostText, false), white)
  assert.equal(onInkSide(nearBlack, frostInk, true), nearBlack)
  // A hot end on the paper's side is lifted to the ink's luminance, which is
  // the only floor an unreadable surface offers.
  assert.ok(luminance(onInkSide(frostUrgent, frostText, false)) >= luminance(frostText) - 1e-9)

  // The shell hands back the theme's own text colour when it paired that ink
  // with the theme background; any other ink was adapted to the wallpaper.
  assert.equal(sameColor(rgb("#0a0f1c"), rgb("#0a0f1c")), true)
  assert.equal(sameColor(rgb("#0a0f1c"), rgb("#0a0f1d")), false)
  assert.equal(sameColor(rgb("#0a0f1c"), null), false)

  // The same sweep over every surface the plugin can paint on, once per leg and
  // each with its own literal, so neither leg can be lowered into the other.
  for (const paper of [frostBar, frostPaper, rgb("#ffffff"), rgb("#eff1f5")]) {
    const ink = luminance(paper) > 0.18 ? frostInk : frostText
    const textHot = legibleHot(frostUrgent, ink, paper, 4.5)
    for (let i = 0; i <= 20; i++) {
      const step = mixColor(ink, textHot, i / 20)
      assert.ok(contrastRatio(step, paper) >= 4.5,
        `TEXT leg on ${JSON.stringify(paper)}: step ${i / 20} is ${contrastRatio(step, paper).toFixed(2)}:1, below 4.5`)
    }
  }
  for (const paper of [frostBar, frostPaper, rgb("#ffffff"), rgb("#eff1f5")]) {
    const ink = luminance(paper) > 0.18 ? frostInk : frostText
    const markHot = legibleHot(frostUrgent, ink, paper, 3)
    for (let i = 0; i <= 20; i++) {
      const step = mixColor(ink, markHot, i / 20)
      assert.ok(contrastRatio(step, paper) >= 3,
        `MARK leg on ${JSON.stringify(paper)}: step ${i / 20} is ${contrastRatio(step, paper).toFixed(2)}:1, below 3`)
    }
  }

  // No colour is invented: a surface the theme already reads returns the
  // theme's own urgent unchanged, object and all.
  assert.equal(legibleHot(frostUrgent, frostInk, frostBar, 1), frostUrgent)

  // The text leg: the figure, its unit, the mode label, the glyph and the rule
  // that marks critical. Its own assertion, with the literal floor in it, so an
  // edit that lowers the text end to the gauge end fails here and only here.
  const textEnd = legibleHot(frostUrgent, frostInk, frostPaper, 4.5)
  for (let i = 0; i <= 20; i++) {
    const step = mixColor(frostInk, textEnd, i / 20)
    assert.ok(contrastRatio(step, frostPaper) >= 4.5,
      `TEXT leg: step ${i / 20} of the ramp is ${contrastRatio(step, frostPaper).toFixed(2)}:1, below 4.5`)
  }

  // The mark leg: the gauge fill and its border. Also its own assertion.
  const markEnd = legibleHot(frostUrgent, frostInk, frostPaper, 3)
  for (let i = 0; i <= 20; i++) {
    const step = mixColor(frostInk, markEnd, i / 20)
    assert.ok(contrastRatio(step, frostPaper) >= 3,
      `MARK leg: step ${i / 20} of the ramp is ${contrastRatio(step, frostPaper).toFixed(2)}:1, below 3`)
  }

  // The two ends differ on purpose: the text end sits closer to the ink.
  assert.ok(luminance(textEnd) < luminance(markEnd),
    "the text end must be darker than the gauge end, not the same colour")
  // A surface whose own ink cannot reach the floor stops at the ink instead of
  // inventing a colour, so the caller can see and report the ceiling.
  assert.equal(legibleHot(frostUrgent, frostUrgent, frostPaper, 4.5), frostUrgent)

  // A panel's ink is chosen for the panel card, not for the bar it hangs off: a
  // theme that inks a light bar dark must not black out the panel too.
  const frostCard = rgb("#0a0f1c")
  assert.equal(bestInk([frostInk, frostText], frostCard), frostText)
  assert.equal(bestInk([frostInk, frostText, null], frostCard), frostText)
  assert.equal(bestInk([frostText, frostInk], frostCard), frostText)
  // On a light card the dark ink wins, whichever order it is offered in.
  const lightCard = rgb("#eff1f5")
  assert.equal(bestInk([frostText, frostInk], lightCard), frostInk)
  assert.equal(bestInk([], lightCard), null)
  assert.equal(bestInk(null, lightCard), null)

  // Degenerate input cannot throw or return an unreadable colour.
  assert.equal(Number.isFinite(contrastRatio(null, frostPaper)), true)
  assert.equal(Number.isFinite(legibleHot(frostUrgent, frostInk, frostPaper, NaN).r), true)
  assert.equal(mixColor(frostUrgent, frostInk, NaN).r, frostUrgent.r)
  assert.equal(Number.isFinite(onInkSide(frostUrgent, frostInk, true).r), true)
}

// --- parseProcTop GPU fields -------------------------------------------------
{
  const parsed = parseProcTop(JSON.stringify({
    token: 7,
    groupedBy: "scope",
    procs: [
      { pid: 42, name: "blender", count: 2, cpu: 15.2, rssKib: 409600, memPct: 2.5, gpu: 64.5, gpuMemKib: 1048576, gpuTag: "NVIDIA" },
      { pid: 99, name: "idle", count: 1, cpu: 0, rssKib: 1024, memPct: 0.1, gpu: 150, gpuMemKib: -5, gpuTag: "bad\nline" }
    ]
  }), 6)
  assert.equal(parsed.token, 7)
  assert.equal(parsed.rows.length, 2)
  assert.equal(parsed.rows[0].gpu, 64.5)
  assert.equal(parsed.rows[0].gpuMemKib, 1048576)
  assert.equal(parsed.rows[0].gpuTag, "NVIDIA")
  assert.equal(parsed.rows[1].gpu, 100)
  assert.equal(parsed.rows[1].gpuMemKib, 0)
  assert.equal(parsed.rows[1].gpuTag, "bad line")
}
