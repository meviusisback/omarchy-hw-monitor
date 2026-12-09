import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Telemetry readouts for GPU, CPU, Temperatures, and Memory in the Omarchy bar
// with rich per-item data selection, ordering, and formatting controls.
//
// Left click opens the Omarchy system panel popup (or runs clickCommand if set).
// Right click walks the display modes and remembers the choice; middle click resamples.
Panel {
  id: root
  moduleName: "meviusisback.hw-monitor"
  ipcTarget: "meviusisback.hw-monitor"
  manageIpc: false

  readonly property bool vertical: bar ? bar.vertical : false

  function broadcast(method) {
    var items = bar && typeof bar.moduleWidgets === "function"
      ? bar.moduleWidgets(moduleName) : [root]
    for (var i = 0; i < items.length; i++) {
      if (items[i] && typeof items[i][method] === "function") items[i][method]()
    }
  }

  // Four states, cycled by right click:
  //   icons    Sleek component glyphs + live figures (Noctalia-style readout, default)
  //   compact  glyphs + gauges
  //   full     glyphs + gauges + temperatures
  //   labels   Waybar-style text readout — GPU 0% · CPU 34% · TEMP 46°C · RAM 11/23G
  readonly property var modes: ["icons", "compact", "full", "labels"]
  readonly property string mode: {
    var want = String(setting("mode", "icons")).trim().toLowerCase()
    return modes.indexOf(want) === -1 ? "icons" : want
  }

  readonly property string nextMode: modes[(modes.indexOf(mode) + 1) % modes.length]
  readonly property bool labelled: mode === "labels" && !vertical
  readonly property bool showTemps: mode !== "compact" && !vertical
  readonly property bool showValues: (labelled || mode === "icons" || boolSetting("showValues", false)) && !vertical
  readonly property bool showGauges: boolSetting("showGauges", mode !== "icons" && mode !== "labels")
  readonly property bool showClocks: boolSetting("showClocks", false) && !vertical

  readonly property var monitors: {
    var raw = setting("monitors", [])
    if (raw === undefined || raw === null) return []
    if (raw instanceof Array) return raw.map(String)
    var text = String(raw).trim()
    return text === "" ? [] : text.split(/[,\s]+/)
  }

  readonly property string screenName: {
    var window = root.QsWindow ? root.QsWindow.window : null
    return window && window.screen ? String(window.screen.name) : ""
  }

  readonly property bool onThisScreen: monitors.length === 0 || screenName === ""
    || monitors.indexOf(screenName) !== -1

  // -------------------------------------------------------- data selection

  readonly property bool showGpu: boolSetting("showGpu", true)
  readonly property bool showCpu: boolSetting("showCpu", true)
  readonly property bool showCpuTemp: boolSetting("showCpuTemp", true)
  readonly property bool showGpuTemp: boolSetting("showGpuTemp", false)
  readonly property bool showRam: boolSetting("showRam", true)
  readonly property bool showTopProcs: boolSetting("showTopProcs", true)

  // Whether the selected card exposes a load counter at all: a busy percentage,
  // Intel engine utilization, VRAM, or nvidia-smi. A -1 reading alone is not
  // proof of absence — it also means "not sampled yet", which would otherwise
  // flip a load card into its temperature cell for the first sample.
  readonly property bool gpuHasCounter: hw.hasGpu && !!(hw.gpuInfo.busyPath || hw.intelDrmCard
    || hw.gpuInfo.vramTotalPath || hw.gpuIsNvidia)

  readonly property var itemOrder: {
    var raw = setting("itemsOrder", ["gpu", "cpu", "cpu-temp", "ram"])
    if (raw instanceof Array) return raw.map(function(s) { return String(s).trim().toLowerCase() })
    var text = String(raw || "").trim().toLowerCase()
    return text === "" ? ["gpu", "cpu", "cpu-temp", "ram"] : text.split(/[,\s]+/)
  }

  // ------------------------------------------------------------ formatting

  readonly property bool fahrenheit: boolSetting("fahrenheit", false)
  readonly property string ramFormat: {
    var want = String(setting("ramFormat", "used/total")).trim().toLowerCase()
    return ["used/total", "used", "percent", "free", "available"].indexOf(want) === -1 ? "used/total" : want
  }

  readonly property string tempFormat: {
    var want = String(setting("tempFormat", "degree-unit")).trim().toLowerCase()
    return ["degree-unit", "degree", "unit", "unit-lower", "bare"].indexOf(want) === -1 ? "degree-unit" : want
  }

  readonly property string percentPad: {
    var want = String(setting("percentPad", mode === "icons" ? "none" : "zero")).trim().toLowerCase()
    if (want === "space") want = "trail"
    return ["lead", "zero", "trail", "none"].indexOf(want) === -1 ? (mode === "icons" ? "none" : "zero") : want
  }

  readonly property real padOpacity: {
    var n = Number(setting("padOpacity", 0.3))
    return isFinite(n) ? Math.max(0, Math.min(1, n)) : 0.3
  }

  readonly property int iconSizeSetting: intSetting("iconSize", 0, 0, 48)
  readonly property int iconSize: iconSizeSetting > 0 ? iconSizeSetting : Style.bar.iconFont
  readonly property int valueSize: Math.max(9, Math.round(iconSize * 0.92))

  readonly property int warnPercent: intSetting("warnPercent", 70, 1, 100)
  readonly property int criticalPercent: intSetting("criticalPercent", 90, 1, 100)
  readonly property int warnTempC: intSetting("warnTempC", 75, 1, 150)
  readonly property int criticalTempC: intSetting("criticalTempC", 90, 1, 150)

  readonly property string clickCommand: String(setting("clickCommand", ""))

  // ----------------------------------------------------------------- glyphs

  readonly property string gpuIcon: String(setting("gpuIcon", "󰾲"))
  readonly property string cpuIcon: String(setting("cpuIcon", ""))
  readonly property string tempIcon: String(setting("tempIcon", ""))
  readonly property string gpuTempIcon: String(setting("gpuTempIcon", "󰔏"))
  readonly property string ramIcon: String(setting("ramIcon", ""))
  readonly property string clockIcon: String(setting("clockIcon", "󰓅"))

  readonly property int gpuIconRotation: intSetting("gpuIconRotation", 0, -360, 360)
  readonly property int cpuIconRotation: intSetting("cpuIconRotation", 0, -360, 360)
  readonly property int tempIconRotation: intSetting("tempIconRotation", 0, -360, 360)
  readonly property int ramIconRotation: intSetting("ramIconRotation", 0, -360, 360)

  function boolSetting(name, fallback) {
    var value = setting(name, fallback)
    if (typeof value === "boolean") return value
    var text = String(value).trim().toLowerCase()
    if (["true", "1", "yes", "on"].indexOf(text) !== -1) return true
    if (["false", "0", "no", "off"].indexOf(text) !== -1) return false
    return fallback
  }

  function intSetting(name, fallback, min, max) {
    var n = parseInt(String(setting(name, fallback)), 10)
    if (!isFinite(n)) n = fallback
    return Math.max(min, Math.min(max, n))
  }

  // ------------------------------------------------------------------ color

  readonly property color base: bar ? bar.barForeground : Commons.Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // Where these marks are painted. An opaque bar paints `background`. A clear
  // one paints the wallpaper, which QML cannot read — but the ink it was handed
  // says which case that is: the theme's own bar text means the theme paired
  // that ink with its background (a glassy bar, or the mist the shell draws when
  // the wallpaper cannot hold contrast), so the background is the surface and it
  // can be measured. Any other ink was adapted to the wallpaper itself, and then
  // no surface colour exists to measure against.
  readonly property bool inkIsTheme: !!bar && Model.sameColor(bar.barForeground, Commons.Color.bar.text)
  readonly property bool surfaceKnown: !bar || bar.transparent === false || inkIsTheme
  readonly property color surface: bar && bar.transparent === false ? bar.background : Commons.Color.background

  // A clear bar's ink is the shell's choice between the theme's background and
  // its foreground (omarchy-bar-text-color). The one it did not pick is the
  // side the wallpaper is on.
  readonly property bool paperIsLight: Model.contrastRatio(base, Commons.Color.background)
    < Model.contrastRatio(base, Commons.Color.foreground)

  // Two floors, because two things climb the same ramp. Everything a person
  // reads — the figure and its unit, the temperature figure, the mode label, the
  // glyph next to them and the rule that marks critical — is text here: it
  // carries a state only if it reads, so 4.5:1 (WCAG AA body text). The gauge is
  // the one graphical mark, so its fill and border get 3:1 (WCAG AA non-text
  // contrast). One floor for both would either leave the figure at 3:1 or drag
  // the gauge up to 4.5 with it; they are allowed to end on different steps, and
  // the figure is the one that must stay readable.
  readonly property real textFloor: 4.5
  readonly property real markFloor: 3

  // The warm end of a severity blend. The theme's urgent is chosen against the
  // theme background, not against the surface above, so it can land on the
  // surface it is drawn on: on frost #869aac over #8a9bab is 1.02:1, invisible
  // at the exact moment the reading turns critical. Measured here, per surface
  // and at runtime, and pulled toward the ink until it clears `floor`. On a
  // surface that cannot be read, the ink's own luminance is the floor instead:
  // equal luminance is equal contrast on whatever colour is behind the bar.
  function hotEnd(floor) {
    var urgent = bar ? bar.urgent : Commons.Color.urgent
    var ink = surfaceKnown
      ? Model.legibleHot(urgent, base, surface, floor)
      : Model.onInkSide(urgent, base, paperIsLight)
    return Qt.rgba(ink.r, ink.g, ink.b, ink.a)
  }

  // The end the figures warm to, and the end the gauges and glyphs warm to.
  readonly property color hot: hotEnd(textFloor)
  readonly property color hotMark: hotEnd(markFloor)

  // The mode label and every other dimmed text: dimmed from the ink, but never
  // below the text floor on the surface it is painted on.
  readonly property color dim: {
    var wanted = Qt.darker(base, 1.45)
    var ink = surfaceKnown
      ? Model.legibleHot(wanted, base, surface, textFloor)
      : Model.onInkSide(wanted, base, paperIsLight)
    return Qt.rgba(ink.r, ink.g, ink.b, ink.a)
  }

  function rampColor(from, to, amount) {
    if (!(amount > 0)) return from
    var t = Math.min(1, amount)
    return Qt.rgba(from.r + (to.r - from.r) * t,
                   from.g + (to.g - from.g) * t,
                   from.b + (to.b - from.b) * t,
                   from.a)
  }

  // Text warms to the text floor; glyphs, gauges and their borders to the mark
  // floor. Same ramp, two ends.
  function warm(from, amount) { return rampColor(from, hot, amount) }
  function warmMark(from, amount) { return rampColor(from, hotMark, amount) }

  function tempRamp(tempC, to) {
    if (!isFinite(tempC) || tempC <= 0) return dim
    if (tempC < 50) return dim
    var t = Math.min(1, Math.max(0, (tempC - 50) / Math.max(1, criticalTempC - 50)))
    return rampColor(base, to, t)
  }
  function tempColor(tempC) { return tempRamp(tempC, hot) }
  function tempMarkColor(tempC) { return tempRamp(tempC, hotMark) }

  readonly property int percentSlot: Math.ceil(percentMetrics.advanceWidth)
  readonly property int tempSlot: Math.ceil(tempMetrics.advanceWidth)
  readonly property int ramSlot: Math.ceil(ramMetrics.advanceWidth)

  TextMetrics {
    id: percentMetrics
    font.family: root.fontFamily
    font.pixelSize: root.valueSize
    text: "100%"
  }

  TextMetrics {
    id: tempMetrics
    font.family: root.fontFamily
    font.pixelSize: root.valueSize
    // Reserve a three-digit reading in the chosen format, so "degree" and
    // "bare" don't carry the width of a unit they never show.
    text: root.tempText(100)
  }

  // Representative widest figure per RAM format; the cell never shrinks below
  // this, so neighbours stop dancing when a digit comes or goes. Wider values
  // still grow naturally instead of clipping.
  TextMetrics {
    id: ramMetrics
    font.family: root.fontFamily
    font.pixelSize: root.valueSize
    text: root.ramFormat === "percent" ? "100%" : (root.ramFormat === "used/total" ? "00.0/00G" : "00.0G")
  }

  // --------------------------------------------------------------- readings

  Service {
    id: hw
    settings: root.settings
    active: root.onThisScreen
  }

  function percentPadFor(value) {
    if (percentPad !== "zero") return ""
    if (!isFinite(value) || value < 0) return ""
    return Math.round(value) < 10 ? "0" : ""
  }

  function percentText(value) {
    if (percentPad === "lead") return Model.padLeft(Model.formatPercent(value), 3)
    return Model.formatPercent(value)
  }

  function tempText(celsius) {
    var figure = Model.tempNumber(celsius, fahrenheit)
    if (figure === "–") return Model.padLeft(figure, 3)

    var unit = fahrenheit ? "F" : "C"
    var text = figure
    if (tempFormat === "degree-unit") text += "°" + unit
    else if (tempFormat === "degree") text += "°"
    else if (tempFormat === "unit") text += unit
    else if (tempFormat === "unit-lower") text += unit.toLowerCase()
    return (labelled || percentPad === "lead") ? Model.padLeft(text, 3) : text
  }

  function ramText() {
    if (ramFormat === "percent") return percentText(hw.ramView ? hw.ramView.percent : -1)
    if (!hw.ramView) return "–"

    var usedGib = Model.gibFromKib(hw.ramView.usedKib)
    var totalGib = Model.gibFromKib(hw.ramView.totalKib)
    var availGib = Model.gibFromKib(hw.ramView.availableKib)

    if (ramFormat === "used") {
      return Model.formatGibPrecise(usedGib) + "G"
    }

    if (ramFormat === "free" || ramFormat === "available") {
      return Model.formatGibPrecise(availGib) + "G"
    }

    if (labelled) {
      return Model.formatGibPrecise(usedGib) + "/" + Model.formatGib(totalGib) + "G"
    }

    if (mode === "icons") {
      return Model.formatGib(usedGib) + "/" + Model.formatGib(totalGib) + "G"
    }

    var used = Model.formatGib(usedGib)
    var total = Model.formatGib(totalGib)
    return Model.padLeft(used, 3) + "/" + total
  }

  // ------------------------------------------------------------- cell output

  readonly property var cells: {
    var cellMap = {}

    // GPU Load
    if (showGpu && hw.hasGpu && gpuHasCounter) {
      var busy = hw.gpuPercent
      var meterValue = busy >= 0 ? busy : hw.gpuVramPercent
      cellMap["gpu"] = {
        key: "gpu",
        label: "GPU",
        icon: gpuIcon,
        iconRotation: gpuIconRotation,
        value: percentText(meterValue),
        pad: percentPadFor(meterValue),
        slotted: percentPad === "trail",
        temp: (mode === "full" || mode === "labels") && hw.gpuTempC > 0 ? tempText(hw.gpuTempC) : "",
        tempC: hw.gpuTempC,
        clock: Model.formatGhzShort(hw.gpuMhz),
        ratio: meterValue >= 0 ? meterValue / 100 : 0,
        severity: Model.severity(busy, warnPercent, criticalPercent),
        critical: busy >= criticalPercent
      }
    }

    // CPU Load
    if (showCpu) {
      cellMap["cpu"] = {
        key: "cpu",
        label: "CPU",
        icon: cpuIcon,
        iconRotation: cpuIconRotation,
        value: percentText(hw.cpuPercent),
        pad: percentPadFor(hw.cpuPercent),
        slotted: percentPad === "trail",
        temp: (mode === "full" || mode === "labels") && hw.cpuTempC > 0 ? tempText(hw.cpuTempC) : "",
        tempC: hw.cpuTempC,
        clock: Model.formatGhzShort(hw.cpuMhz),
        ratio: hw.cpuPercent >= 0 ? hw.cpuPercent / 100 : 0,
        severity: Model.severity(hw.cpuPercent, warnPercent, criticalPercent),
        critical: hw.cpuPercent >= criticalPercent
      }
    }

    // CPU Temperature (standalone cell used in 'icons' mode)
    if (showCpuTemp && hw.cpuTempC > 0 && showTemps && mode === "icons") {
      cellMap["cpu-temp"] = {
        key: "cpu-temp",
        label: "TEMP",
        icon: tempIcon,
        iconRotation: tempIconRotation,
        value: tempText(hw.cpuTempC),
        pad: "",
        slotted: false,
        temp: "",
        tempC: hw.cpuTempC,
        clock: "",
        ratio: Math.min(1, Math.max(0, (hw.cpuTempC - 30) / Math.max(1, criticalTempC - 30))),
        severity: Model.severity(hw.cpuTempC, warnTempC, criticalTempC),
        critical: hw.cpuTempC >= criticalTempC
      }
    }

    // GPU Temperature (standalone cell in 'icons' mode, and for a card with no
    // load counter, whose temperature has no load cell to ride on)
    if (showGpuTemp && hw.hasGpu && hw.gpuTempC > 0 && showTemps
        && (mode === "icons" || !gpuHasCounter)) {
      cellMap["gpu-temp"] = {
        key: "gpu-temp",
        label: "GPU°",
        icon: gpuTempIcon,
        iconRotation: gpuIconRotation,
        value: tempText(hw.gpuTempC),
        pad: "",
        slotted: false,
        // `full` keeps figures off by default; the temperature row is what
        // carries them there, since this cell has no load figure to add to.
        temp: mode === "full" && !showValues ? tempText(hw.gpuTempC) : "",
        tempC: hw.gpuTempC,
        clock: "",
        ratio: Math.min(1, Math.max(0, (hw.gpuTempC - 30) / Math.max(1, criticalTempC - 30))),
        severity: Model.severity(hw.gpuTempC, warnTempC, criticalTempC),
        critical: hw.gpuTempC >= criticalTempC
      }
    }

    // RAM
    if (showRam) {
      cellMap["ram"] = {
        key: "ram",
        label: "RAM",
        icon: ramIcon,
        iconRotation: ramIconRotation,
        value: ramText(),
        pad: "",
        slotted: false,
        temp: "",
        tempC: -1,
        clock: "",
        // Same object the panel reads, so the bar's fill and colour cannot
        // disagree with the panel's figure for the same machine.
        ratio: hw.ramView && hw.ramView.percent >= 0 ? hw.ramView.percent / 100 : 0,
        severity: Model.severity(hw.ramView ? hw.ramView.percent : -1, warnPercent, criticalPercent),
        critical: !!hw.ramView && hw.ramView.percent >= criticalPercent
      }
    }

    var out = []
    var added = {}
    for (var i = 0; i < itemOrder.length; i++) {
      var k = itemOrder[i]
      if (cellMap[k] && !added[k]) {
        out.push(cellMap[k])
        added[k] = true
      }
    }
    // Append any enabled items not in itemOrder
    var fallbackOrder = ["gpu", "cpu", "cpu-temp", "gpu-temp", "ram"]
    for (var j = 0; j < fallbackOrder.length; j++) {
      var fk = fallbackOrder[j]
      if (cellMap[fk] && !added[fk]) {
        out.push(cellMap[fk])
        added[fk] = true
      }
    }

    return out
  }

  // `cells` is a new array on every sample, and a Repeater handed a new array
  // destroys and rebuilds every cell, which also makes the bar re-measure
  // itself. The Repeaters get the key list instead, a new array only when a
  // cell appears or goes, and each cell reads its current values by key.
  readonly property string cellKeyList: cells.map(function(c) { return c.key }).join(",")
  readonly property var cellKeys: cellKeyList ? cellKeyList.split(",") : []

  function cellFor(key) {
    for (var i = 0; i < cells.length; i++)
      if (cells[i].key === key) return cells[i]
    // A cell just switched off can read once more before its delegate goes.
    return { key: key, label: "", icon: "", iconRotation: 0, value: "", pad: "", slotted: false,
             temp: "", tempC: -1, clock: "", ratio: 0, severity: 0, critical: false }
  }

  // ---------------------------------------------------------------- tooltip

  readonly property string monitorName: {
    var parts = clickCommand.split(/\s+/)
    var last = String(parts[parts.length - 1] || "")
    return last.substring(last.lastIndexOf("/") + 1)
  }

  readonly property string hint: clickCommand === ""
    ? "Hardware · right click for " + nextMode
    : "Click for " + monitorName + " · right click for " + nextMode

  function detail() {
    var lines = []

    var cpu = "CPU  " + Model.formatPercent(hw.cpuPercent)
    if (hw.cpuTempC > 0) cpu += "  ·  " + Model.formatTemp(hw.cpuTempC, fahrenheit)
    if (hw.cpuMhz > 0) cpu += "  ·  " + Model.formatGhz(hw.cpuMhz)
    lines.push(cpu)
    if (hw.cpuInfo && hw.cpuInfo.model) {
      lines.push(hw.cpuInfo.model + " · " + hw.cpuInfo.cores + "C/" + hw.cpuInfo.threads + "T")
    }
    if (hw.load) {
      lines.push("Load " + hw.load.one.toFixed(2) + "  " + hw.load.five.toFixed(2) + "  " + hw.load.fifteen.toFixed(2))
    }

    if (hw.hasGpu) {
      lines.push("")
      var gpu = (hw.intelDrmCard !== "" ? "GPU (busiest engine)  " : "GPU  ")
        + Model.formatPercent(hw.gpuPercent)
      if (hw.gpuTempC > 0) gpu += "  ·  " + Model.formatTemp(hw.gpuTempC, fahrenheit)
      if (hw.gpuWatts >= 0) gpu += "  ·  " + Model.formatWatts(hw.gpuWatts)
      lines.push(gpu)
      lines.push(String(hw.gpuInfo.name))
      if (hw.gpuVramTotalBytes > 0) {
        lines.push((hw.gpuMemShared ? "Memory " : "VRAM ") + Model.formatGib(Model.gibFromBytes(hw.gpuMem.usedBytes)) + " / "
                   + Model.formatGib(Model.gibFromBytes(hw.gpuMem.totalBytes)) + "G  ·  "
                   + Model.formatPercent(hw.gpuVramPercent))
        if (hw.gpuMemShared) {
          lines.push("Dedicated " + Model.formatGib(Model.gibFromBytes(hw.gpuVramTotalBytes)) + "G  ·  Shared "
                     + Model.formatSharedMemory(hw.gpuGttUsedBytes, hw.gpuGttTotalBytes))
        }
      }
      var extras = []
      if (hw.gpuRpm >= 0) extras.push("Fan " + Model.formatRpm(hw.gpuRpm))
      if (hw.gpuMhz > 0) extras.push(Model.formatGhz(hw.gpuMhz))
      if (extras.length > 0) lines.push(extras.join("  ·  "))
    }

    // RAM comes from ramView only: the panel reads the same object, so the bar
    // and the panel cannot show two totals for the same machine. Cache and swap
    // are meminfo fields ramView does not carry, and nothing else shows them.
    if (hw.ramView) {
      lines.push("")
      lines.push("RAM  " + Model.formatGib(Model.gibFromKib(hw.ramView.usedKib)) + " / "
                 + Model.formatGib(Model.gibFromKib(hw.ramView.totalKib)) + "G  ·  "
                 + Model.formatPercent(hw.ramView.percent))
      if (hw.memory) {
        lines.push("Cache " + Model.formatGib(Model.gibFromKib(hw.memory.cachedKib)) + "G"
                   + (hw.memory.swapTotalKib > 0
                      ? "  ·  Swap " + Model.formatGib(Model.gibFromKib(hw.memory.swapUsedKib)) + " / "
                        + Model.formatGib(Model.gibFromKib(hw.memory.swapTotalKib)) + "G"
                      : ""))
      }
    }

    return lines.join("\n")
  }

  // ----------------------------------------------------------------- actions

  function refresh() {
    hw.sample()
  }

  function currentEntry() {
    var config = root.bar && root.bar.shell ? root.bar.shell.shellConfig : null
    var layout = config && config.bar ? config.bar.layout : null
    var sections = ["left", "center", "right"]
    for (var s = 0; layout && s < sections.length; s++) {
      var entries = layout[sections[s]] || []
      for (var i = 0; i < entries.length; i++) {
        if (entries[i] && String(entries[i].id) === root.moduleName) return entries[i]
      }
    }
    return root.settings || {}
  }

  function persistSetting(key, value) {
    var live = currentEntry()
    var entry = { id: root.moduleName }
    for (var k in live) if (k !== "id") entry[k] = live[k]
    entry[key] = value
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function") {
      root.bar.shell.updateEntryInline(root.moduleName, entry)
    }
  }

  function cycleMode() {
    var live = currentEntry()

    var from = String(live.mode === undefined || live.mode === null ? mode : live.mode).trim().toLowerCase()
    if (modes.indexOf(from) === -1) from = mode
    var next = modes[(modes.indexOf(from) + 1) % modes.length]

    persistSetting("mode", next)
  }

  function toggleFahrenheit() {
    persistSetting("fahrenheit", !fahrenheit)
  }

  function launchMonitor() {
    if (clickCommand === "") {
      root.toggle()
      return
    }
    if (root.bar) root.bar.run(clickCommand)
    else Quickshell.execDetached(["bash", "-lc", clickCommand])
  }

  IpcHandler {
    target: "meviusisback.hw-monitor"

    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function toggleFahrenheit(): void { root.toggleFahrenheit() }
    function refresh(): void { root.broadcast("refresh") }
    function cycleMode(): void { root.cycleMode() }
    function status(): string { return root.detail() }
  }

  // ------------------------------------------------------------------ layout

  readonly property int glyphBox: Math.max(Style.bar.iconCanvas, iconSize + Style.space(2))
  readonly property int contentHeight: Math.max(glyphBox, Style.space(15))
  readonly property int gaugeWidth: Math.max(6, Math.round(iconSize * 0.45))
  readonly property int gaugeHeight: Math.max(11, Math.round(iconSize * 0.9))

  visible: onThisScreen
  implicitWidth: onThisScreen ? button.implicitWidth : 0
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: root.cells.length > 0
    tooltipText: root.hint
    horizontalMargin: 6
    fixedWidth: root.vertical ? -1 : Math.ceil(horizontalCells.implicitWidth + button.scaledHorizontalMargin * 2)
    fixedHeight: root.vertical ? Math.ceil(verticalCells.implicitHeight + Style.space(8)) : -1

    onPressed: function(pressedButton) {
      if (pressedButton === Qt.RightButton) root.cycleMode()
      else if (pressedButton === Qt.MiddleButton) root.refresh()
      else root.launchMonitor()
    }

    Row {
      id: horizontalCells
      visible: !root.vertical
      anchors.centerIn: parent
      spacing: Style.space(root.mode === "icons" ? 14 : 8)

      Repeater {
        model: root.vertical ? [] : root.cellKeys
        delegate: cell
      }
    }

    Column {
      id: verticalCells
      visible: root.vertical
      anchors.centerIn: parent
      spacing: Style.space(5)

      Repeater {
        model: root.vertical ? root.cellKeys : []
        delegate: cell
      }
    }
  }

  SystemPanel {
    id: systemPanel
    anchorItem: button
    bar: root.bar
    owner: root
    open: root.opened
    hw: hw
    mode: root.mode
    showGpu: root.showGpu
    showCpu: root.showCpu
    showCpuTemp: root.showCpuTemp
    showGpuTemp: root.showGpuTemp
    showRam: root.showRam
    showTopProcs: root.showTopProcs
    showClocks: root.showClocks
    showGauges: root.showGauges
    ramFormat: root.ramFormat
    tempFormat: root.tempFormat
    fahrenheit: root.fahrenheit
    warnPercent: root.warnPercent
    criticalPercent: root.criticalPercent
    warnTempC: root.warnTempC
    criticalTempC: root.criticalTempC
  }

  // A component group: glyph + figure (+ temp)
  Component {
    id: cell

    Row {
      id: group
      required property var modelData
      readonly property var cellData: root.cellFor(modelData)
      spacing: Style.space(4)

      // Every figure cell reserves its slot width: a single-digit value keeps
      // an invisible trailing gap instead of pulling its neighbours around.
      // The old trail-only reservation is subsumed by this. The slot covers the
      // last cell too, so the bar never re-lays itself out when the final
      // reading gains or loses a digit.
      readonly property int figureSlot: group.isTempCell ? root.tempSlot
        : (group.cellData.key === "ram" ? root.ramSlot : root.percentSlot)
      readonly property real slack: root.showValues
        ? Math.max(0, group.figureSlot - valueText.implicitWidth - spacing)
        : 0

      readonly property bool isTempCell: group.cellData.key === "cpu-temp" || group.cellData.key === "gpu-temp"

      // At or past the critical threshold the colour alone must not be the cue:
      // the warm end is a colour, and a colour can be lost on a surface the
      // theme never checked. The rule under the group and the underlined figure
      // below are shapes, and they survive equal colours.
      readonly property bool critical: group.cellData.critical === true

      TextMetrics {
        id: glyphMetrics
        font.family: root.fontFamily
        font.pixelSize: root.iconSize
        text: group.cellData.icon
      }

      Item {
        readonly property bool turned: Math.abs(group.cellData.iconRotation % 180) === 90
        readonly property real inkWidth: turned
          ? glyphMetrics.tightBoundingRect.height
          : glyphMetrics.tightBoundingRect.width

        visible: !root.labelled
        width: visible ? Math.max(1, Math.ceil(inkWidth)) : 0
        height: root.contentHeight

        // The cue for the modes that show no figure (compact, full without
        // values): a rule under the glyph, one pixel of shape, no layout shift.
        Rectangle {
          visible: group.critical
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          height: Math.max(1, Math.round(Style.space(1) / 2))
          radius: height / 2
          color: group.isTempCell
            ? root.tempColor(group.cellData.tempC)
            : root.warm(root.base, group.cellData.severity)
        }

        OpticalGlyph {
          anchors.fill: parent
          visible: group.cellData.iconRotation === 0
          text: group.cellData.icon
          fontFamily: root.fontFamily
          fontSize: root.iconSize
          color: group.isTempCell
            ? root.tempColor(group.cellData.tempC)
            : root.warm(root.base, group.cellData.severity)
          Behavior on color { ColorAnimation { duration: 240 } }
        }

        Text {
          anchors.centerIn: parent
          visible: group.cellData.iconRotation !== 0
          rotation: group.cellData.iconRotation
          textFormat: Text.PlainText
          text: group.cellData.icon
          color: group.isTempCell
            ? root.tempColor(group.cellData.tempC)
            : root.warm(root.base, group.cellData.severity)
          font.family: root.fontFamily
          font.pixelSize: root.iconSize
          renderType: Text.NativeRendering
          Behavior on color { ColorAnimation { duration: 240 } }
        }
      }

      Gauge {
        visible: root.showGauges && !root.labelled
        height: root.contentHeight
        bodyWidth: root.gaugeWidth
        bodyHeight: root.gaugeHeight
        ratio: group.cellData.ratio
        fillColor: group.isTempCell ? root.tempMarkColor(group.cellData.tempC) : root.warmMark(root.base, group.cellData.severity)
        trackColor: Qt.rgba(root.base.r, root.base.g, root.base.b, 0.14)
        borderColor: Qt.rgba(root.base.r, root.base.g, root.base.b, 0.4)
        glow: group.cellData.severity >= 1
      }

      Text {
        visible: root.labelled
        height: root.contentHeight
        text: group.cellData.label
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: root.valueSize
        font.bold: true
        verticalAlignment: Text.AlignVCenter
        renderType: Text.NativeRendering
      }

      Row {
        visible: root.showValues
        height: root.contentHeight
        spacing: 0

        Text {
          visible: group.cellData.pad !== ""
          height: root.contentHeight
          text: group.cellData.pad
          color: root.warm(root.base, group.cellData.severity)
          opacity: root.padOpacity
          font.family: root.fontFamily
          font.pixelSize: root.valueSize
          verticalAlignment: Text.AlignVCenter
          renderType: Text.NativeRendering
        }

        Text {
          id: valueText
          height: root.contentHeight
          text: group.cellData.value
          // The figure is text carrying the reading: the text floor, not the
          // mark floor the gauge next to it uses.
          color: group.isTempCell
            ? root.tempColor(group.cellData.tempC)
            : root.warm(root.base, group.cellData.severity)
          font.family: root.fontFamily
          font.pixelSize: root.valueSize
          font.bold: !group.isTempCell
          font.underline: group.critical
          verticalAlignment: Text.AlignVCenter
          renderType: Text.NativeRendering
          Behavior on color { ColorAnimation { duration: 240 } }
        }
      }

      Row {
        visible: root.showClocks && group.cellData.clock !== ""
        height: root.contentHeight
        spacing: Style.space(2)

        Text {
          visible: root.clockIcon !== ""
          height: root.contentHeight
          leftPadding: Style.space(2)
          textFormat: Text.PlainText
          text: root.clockIcon
          color: root.warm(root.dim, group.cellData.severity)
          font.family: root.fontFamily
          font.pixelSize: root.valueSize
          verticalAlignment: Text.AlignVCenter
          renderType: Text.NativeRendering
          Behavior on color { ColorAnimation { duration: 240 } }
        }

        Text {
          height: root.contentHeight
          textFormat: Text.PlainText
          text: group.cellData.clock
          color: root.warm(root.dim, group.cellData.severity)
          font.family: root.fontFamily
          font.pixelSize: root.valueSize
          verticalAlignment: Text.AlignVCenter
          renderType: Text.NativeRendering
          Behavior on color { ColorAnimation { duration: 240 } }
        }
      }

      Row {
        visible: root.showTemps && group.cellData.temp !== ""
        height: root.contentHeight
        spacing: Style.space(3)

        Text {
          textFormat: Text.PlainText
          height: root.contentHeight
          text: "·"
          color: Qt.darker(root.base, 1.8)
          font.family: root.fontFamily
          font.pixelSize: root.valueSize
          verticalAlignment: Text.AlignVCenter
          renderType: Text.NativeRendering
        }

        Text {
          textFormat: Text.PlainText
          height: root.contentHeight
          width: Math.max(implicitWidth, root.tempSlot)
          text: group.cellData.temp
          font.underline: group.cellData.tempC >= root.criticalTempC
          color: root.tempColor(group.cellData.tempC)
          font.family: root.fontFamily
          font.pixelSize: root.valueSize
          font.bold: false
          verticalAlignment: Text.AlignVCenter
          renderType: Text.NativeRendering
          Behavior on color { ColorAnimation { duration: 240 } }
        }
      }

      Item {
        visible: group.slack > 0
        width: visible ? group.slack : 0
        height: 1
      }
    }
  }
}
