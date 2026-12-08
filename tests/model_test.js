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

console.log("model tests passed")

// installedBytes from hw-probe must survive parseProbe; junk is dropped.
assert.equal(parseProbe(JSON.stringify({ cpu: {}, gpus: [], memory: { installedBytes: 68719476736 } })).installedRamBytes, 68719476736)
assert.equal(parseProbe(JSON.stringify({ cpu: {}, gpus: [] })).installedRamBytes, 0)
assert.equal(parseProbe(JSON.stringify({ cpu: {}, gpus: [], memory: { installedBytes: "x" } })).installedRamBytes, 0)
assert.equal(parseProbe("").installedRamBytes, 0)

// ramBreakdown: this laptop (64 GiB installed, MemTotal 61 GiB, 2 GiB carve-out, 28 GiB GTT in use).
const GiB = 1024 * 1024 * 1024
const aptMem = parseMemory("MemTotal: " + 61 * 1024 * 1024 + " kB\nMemAvailable: " + 11 * 1024 * 1024 + " kB\n")
const apuRam = ramBreakdown(aptMem, 64 * GiB, 2 * GiB, 28 * GiB, true)
assert.equal(apuRam.shared, true)
assert.equal(apuRam.totalKib, 64 * 1024 * 1024)
assert.equal(apuRam.usedKib, 53 * 1024 * 1024)
assert.equal(apuRam.gpuKib, 30 * 1024 * 1024)
assert.equal(apuRam.appsKib, 23 * 1024 * 1024)
assert.equal(apuRam.appsKib + apuRam.gpuKib, apuRam.usedKib)
assert.ok(Math.abs(apuRam.percent - 100 * 53 / 64) < 1e-9)
// GPU share larger than used memory is clamped: nothing negative.
const clamped = ramBreakdown(aptMem, 64 * GiB, 2 * GiB, 60 * GiB, true)
assert.equal(clamped.appsKib, 0)
assert.equal(clamped.gpuKib, clamped.usedKib)
// Missing installed RAM falls back to MemTotal.
const noDmi = ramBreakdown(aptMem, 0, 2 * GiB, 28 * GiB, true)
assert.equal(noDmi.totalKib, 61 * 1024 * 1024)
assert.equal(noDmi.usedKib, 50 * 1024 * 1024)
// Discrete GPU / no shared memory: exactly /proc/meminfo, installed RAM ignored.
const discrete = ramBreakdown(aptMem, 64 * GiB, 8 * GiB, -1, false)
assert.equal(discrete.shared, false)
assert.equal(discrete.totalKib, aptMem.totalKib)
assert.equal(discrete.usedKib, aptMem.usedKib)
assert.equal(discrete.percent, aptMem.percent)
assert.equal(ramBreakdown(null, 0, 0, 0, true), null)
