import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// First-class Omarchy system popup panel displaying visual telemetry for CPU,
// GPU, Memory, and live CPU load history, with an interactive settings drawer.
KeyboardPanel {
  id: root

  required property QtObject hw
  property bool fahrenheit: false
  property int warnPercent: 70
  property int criticalPercent: 90
  property int warnTempC: 75
  property int criticalTempC: 90

  property string mode: "icons"
  property bool showGpu: true
  property bool showCpu: true
  property bool showCpuTemp: true
  property bool showGpuTemp: false
  property bool showRam: true
  property bool showTopProcs: true
  property bool showClocks: false
  property bool showGauges: false
  property string ramFormat: "used/total"
  property string tempFormat: "degree-unit"
  property bool settingsOpen: false

  signal fahrenheitToggled()

  function persistSetting(key, value) {
    if (root.owner && typeof root.owner.persistSetting === "function") {
      root.owner.persistSetting(key, value)
    }
  }

  function toggleFahrenheit() {
    if (root.owner && typeof root.owner.toggleFahrenheit === "function") {
      root.owner.toggleFahrenheit()
    } else {
      root.fahrenheit = !root.fahrenheit
    }
  }

  // The panel paints its own card, so unlike the bar it can measure the surface
  // its marks sit on. Its ink is the theme's text colour, chosen against that
  // card by the same theme; its hot end is not — that is the theme's urgent,
  // chosen against the theme background. Measured here, per surface and at
  // runtime, and pulled toward the ink until it clears the same floor the bar
  // uses (WCAG AA for large text and the shapes beside it).
  readonly property color surfaceColor: Commons.Color.popups.background
  // Same split as the bar: the figures and labels in the panel are text (4.5:1),
  // the meter and dial fills are graphical marks (3:1).
  readonly property real textFloor: 4.5
  readonly property real markFloor: 3
  // Not the bar's ink: that one was chosen for the bar's surface. A theme that
  // paints a light bar hands us a dark ink, and this card is the theme
  // background, so the bar's ink would vanish into the panel. The bar's ink
  // still wins whenever it reads here, which is every theme whose bar and card
  // share a side of the scale.
  readonly property color baseColor: Model.bestInk(
    [root.bar ? root.bar.foreground : Commons.Color.foreground,
     Commons.Color.foreground, Commons.Color.background], surfaceColor)
  function hotEnd(floor) {
    var urgent = root.bar ? root.bar.urgent : Commons.Color.urgent
    var ink = Model.legibleHot(urgent, baseColor, surfaceColor, floor)
    return Qt.rgba(ink.r, ink.g, ink.b, ink.a)
  }
  readonly property color hotColor: hotEnd(textFloor)
  readonly property color markColor: hotEnd(markFloor)
  readonly property color dimColor: Qt.darker(baseColor, 1.45)
  readonly property string fontFamily: root.bar ? root.bar.fontFamily : Style.font.family

  // Second colour for the GPU's share of RAM: the panel's own foreground,
  // dimmed, so it reads apart from the accent-coloured CPU share on any theme.
  readonly property color gpuShareColor: Qt.darker(baseColor, 1.2)
  readonly property bool ramShared: hw.ramView ? hw.ramView.shared : false
  // Displayed used/CPU/GPU strings; in shared mode they always add up exactly.
  readonly property var ramSplit: hw.ramView
    ? Model.splitForDisplay(Model.gibFromKib(hw.ramView.usedKib), Model.gibFromKib(hw.ramView.gpuKib)) : null
  readonly property string ramUsedText: ramSplit ? (ramShared ? ramSplit.used : Model.formatGib(Model.gibFromKib(hw.ramView.usedKib))) : "–"

  function warm(from, amount) {
    if (!(amount > 0)) return from
    var t = Math.min(1, amount)
    return Qt.rgba(from.r + (hotColor.r - from.r) * t,
                   from.g + (hotColor.g - from.g) * t,
                   from.b + (hotColor.b - from.b) * t,
                   from.a)
  }

  // Gradiente della sezione Top processi: base verso l'accent del tema
  // (blu chiaro), mai verso urgent — la severità resta leggibile senza urlare.
  function accentMix(amount) {
    if (!(amount > 0)) return baseColor
    var t = Math.min(1, amount)
    return Qt.rgba(baseColor.r + (Commons.Color.accent.r - baseColor.r) * t,
                   baseColor.g + (Commons.Color.accent.g - baseColor.g) * t,
                   baseColor.b + (Commons.Color.accent.b - baseColor.b) * t,
                   baseColor.a)
  }

  function warmMark(from, amount) {
    if (!(amount > 0)) return from
    var t = Math.min(1, amount)
    return Qt.rgba(from.r + (markColor.r - from.r) * t,
                   from.g + (markColor.g - from.g) * t,
                   from.b + (markColor.b - from.b) * t,
                   from.a)
  }

  function tempColor(tempC) {
    if (!isFinite(tempC) || tempC <= 0) return dimColor
    if (tempC < 50) return dimColor
    var t = Math.min(1, Math.max(0, (tempC - 50) / Math.max(1, criticalTempC - 50)))
    return Qt.rgba(baseColor.r + (hotColor.r - baseColor.r) * t,
                   baseColor.g + (hotColor.g - baseColor.g) * t,
                   baseColor.b + (hotColor.b - baseColor.b) * t,
                   baseColor.a)
  }

  // Ring buffer for the last 60 seconds of CPU samples.
  // Sampled while the panel is open; cleared when closed to avoid background overhead.
  property var cpuHistory: []

  readonly property var sparklinePoints: {
    var list = []
    var n = cpuHistory ? cpuHistory.length : 0
    if (n < 2) return list
    var w = sparklineBox.width - Style.space(8)
    var h = sparklineBox.height - Style.space(8)
    for (var i = 0; i < n; i++) {
      var px = Style.space(4) + (i / (n - 1)) * w
      var v = Math.max(0, Math.min(100, Number(cpuHistory[i]) || 0))
      var py = Style.space(4) + h - (v / 100) * h
      list.push(Qt.point(px, py))
    }
    return list
  }

  readonly property point sparklineFirst: sparklinePoints.length > 0 ? sparklinePoints[0] : Qt.point(0, sparklineBox.height)

  readonly property var sparklineFillPoints: {
    if (sparklinePoints.length < 2) return []
    var list = sparklinePoints.slice()
    var w = sparklineBox.width - Style.space(4)
    var h = sparklineBox.height - Style.space(4)
    list.push(Qt.point(w, h))
    list.push(Qt.point(Style.space(4), h))
    return list
  }

  onOpenChanged: {
    if (open) {
      hw.sample()
      // Sampling is authorized only while the panel is open AND the section
      // is visible. Service also gates on showTopProcs; keep this flag honest
      // so the two agree instead of relying on one side alone.
      hw.procPanelOpen = root.showTopProcs
      hw.refreshProcTop()
      var initial = hw.cpuPercent >= 0 ? hw.cpuPercent : 0
      root.cpuHistory = [initial, initial]
    } else {
      root.cpuHistory = []
      root.settingsOpen = false
      // Chiudere il pannello revoca l'autorizzazione a campionare. Il Service
      // bumpa l'epoch e killa il worker: un output tardivo arriva con l'epoch
      // vecchia e viene scartato dal collector.
      hw._cancelProcTopSample()
      hw.procPanelOpen = false
    }
  }

  onShowTopProcsChanged: {
    // Section spenta mentre il pannello è aperto: revoca anche lì, così
    // procPanelOpen resta onesto e il Service annulla il run in volo.
    if (!root.open) return
    if (root.showTopProcs) {
      hw.procPanelOpen = true
    } else {
      hw._cancelProcTopSample()
      hw.procPanelOpen = false
    }
  }

  focusTarget: keyCatcher
  contentWidth: fittedContentWidth(Style.space(500))
  contentHeight: fittedContentHeight(panelColumn.implicitHeight + Style.space(16), Style.space(1100))

  PanelKeyCatcher {
    id: keyCatcher
    anchors.fill: parent
    onCloseRequested: root.close()
    // root.owner is the Panel widget root (Widget.qml sets owner: root),
    // which is what Bar.switchPanelFrom expects.
    onTabRequested: function(direction) {
      if (root.owner && typeof root.owner.switchPanel === "function") {
        root.owner.switchPanel(direction)
      }
    }
    onTextKey: function(t) {
      if (t === "r" || t === "R") {
        hw.sample()
      } else if (t === "c" || t === "C" || t === "f" || t === "F") {
        root.toggleFahrenheit()
      } else if (t === "s" || t === "S") {
        root.settingsOpen = !root.settingsOpen
      }
    }

    Timer {
      id: historyTimer
      interval: 1000
      repeat: true
      running: root.open
      onTriggered: {
        hw.sample()
        hw.refreshProcTop()
        var cur = hw.cpuPercent >= 0 ? hw.cpuPercent : 0
        var arr = root.cpuHistory.slice()
        arr.push(cur)
        if (arr.length > 60) arr.shift()
        root.cpuHistory = arr
      }
    }

    Component.onDestruction: historyTimer.stop()

    Controls.ScrollView {
      id: scrollArea
      anchors.fill: parent
      clip: true
      Controls.ScrollBar.horizontal.policy: Controls.ScrollBar.AlwaysOff
      Controls.ScrollBar.vertical.policy: panelColumn.implicitHeight > scrollArea.height ? Controls.ScrollBar.AsNeeded : Controls.ScrollBar.AlwaysOff

      Binding {
        target: scrollArea.contentItem
        property: "interactive"
        value: panelColumn.implicitHeight > scrollArea.height
      }

      Column {
        id: panelColumn
        width: scrollArea.availableWidth
        spacing: Style.space(12)

        // 1. Header with Processor Name and Settings Gear
        Item {
          width: parent.width
          implicitHeight: Math.max(headerLeft.implicitHeight, settingsButton.implicitHeight)

          Row {
            id: headerLeft
            anchors.left: parent.left
            anchors.right: settingsButton.left
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(10)

            Text {
              textFormat: Text.PlainText
              text: ""
              color: Commons.Color.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.display
              anchors.verticalCenter: parent.verticalCenter
            }

            Column {
              width: parent.width - Style.font.display - Style.space(10)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Text {
                textFormat: Text.PlainText
                text: "Hardware"
                color: root.baseColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.title
                font.bold: true
              }

              Text {
                textFormat: Text.PlainText
                width: parent.width
                wrapMode: Text.Wrap
                text: hw.cpuInfo && hw.cpuInfo.model ? hw.cpuInfo.model : "System Telemetry"
                color: root.dimColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }
          }

          // Gear Icon for In-Panel Settings
          ModeChip {
            id: settingsButton
            label: "\uF013"
            selected: root.settingsOpen
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            onPicked: root.settingsOpen = !root.settingsOpen
          }
        }

        // Animated Settings Drawer
        Rectangle {
          width: parent.width
          visible: root.settingsOpen || height > 0
          height: root.settingsOpen ? settingsCol.implicitHeight + Style.space(20) : 0
          clip: true
          color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.05)
          border.color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.14)
          border.width: 1
          radius: Style.cornerRadius

          Behavior on height {
            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
          }
          opacity: root.settingsOpen ? 1 : 0
          Behavior on opacity {
            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
          }

          Column {
            id: settingsCol
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: Style.space(10)
            spacing: Style.space(10)

            // Settings Header
            Row {
              width: parent.width
              spacing: Style.space(6)

              Text {
                textFormat: Text.PlainText
                text: ""
                color: Commons.Color.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                anchors.verticalCenter: parent.verticalCenter
              }

              Text {
                textFormat: Text.PlainText
                text: "Top Bar Display Settings"
                color: root.baseColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            // Readout Mode
            Row {
              width: parent.width
              spacing: Style.space(8)

              Text {
                width: Style.space(48)
                anchors.verticalCenter: parent.verticalCenter
                text: "Mode"
                color: Qt.darker(root.baseColor, 1.4)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Flow {
                width: parent.width - Style.space(56)
                spacing: Style.space(4)

                ModeChip {
                  label: "Icons"
                  selected: root.mode === "icons"
                  onPicked: root.persistSetting("mode", "icons")
                }
                ModeChip {
                  label: "Compact"
                  selected: root.mode === "compact"
                  onPicked: root.persistSetting("mode", "compact")
                }
                ModeChip {
                  label: "Full"
                  selected: root.mode === "full"
                  onPicked: root.persistSetting("mode", "full")
                }
                ModeChip {
                  label: "Labels"
                  selected: root.mode === "labels"
                  onPicked: root.persistSetting("mode", "labels")
                }
              }
            }

            // Show Components
            Row {
              width: parent.width
              spacing: Style.space(8)

              Text {
                width: Style.space(48)
                anchors.verticalCenter: parent.verticalCenter
                text: "Show"
                color: Qt.darker(root.baseColor, 1.4)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Flow {
                width: parent.width - Style.space(56)
                spacing: Style.space(4)

                ModeChip {
                  label: "󰾲 GPU"
                  selected: root.showGpu
                  onPicked: root.persistSetting("showGpu", !root.showGpu)
                }
                ModeChip {
                  label: " CPU"
                  selected: root.showCpu
                  onPicked: root.persistSetting("showCpu", !root.showCpu)
                }
                ModeChip {
                  label: " CPU Temp"
                  selected: root.showCpuTemp
                  onPicked: root.persistSetting("showCpuTemp", !root.showCpuTemp)
                }
                ModeChip {
                  label: "󰔏 GPU Temp"
                  selected: root.showGpuTemp
                  onPicked: root.persistSetting("showGpuTemp", !root.showGpuTemp)
                }
                ModeChip {
                  label: " RAM"
                  selected: root.showRam
                  onPicked: root.persistSetting("showRam", !root.showRam)
                }
                ModeChip {
                  label: "󰓅 Clocks"
                  selected: root.showClocks
                  onPicked: root.persistSetting("showClocks", !root.showClocks)
                }
                ModeChip {
                  label: "󰁹 Gauges"
                  selected: root.showGauges
                  onPicked: root.persistSetting("showGauges", !root.showGauges)
                }
              }
            }

            // RAM Format
            Row {
              width: parent.width
              spacing: Style.space(8)

              Text {
                width: Style.space(48)
                anchors.verticalCenter: parent.verticalCenter
                text: "RAM"
                color: Qt.darker(root.baseColor, 1.4)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Flow {
                width: parent.width - Style.space(56)
                spacing: Style.space(4)

                ModeChip {
                  label: "Used/Total"
                  selected: root.ramFormat === "used/total"
                  onPicked: root.persistSetting("ramFormat", "used/total")
                }
                ModeChip {
                  label: "Used"
                  selected: root.ramFormat === "used"
                  onPicked: root.persistSetting("ramFormat", "used")
                }
                ModeChip {
                  label: "Percent"
                  selected: root.ramFormat === "percent"
                  onPicked: root.persistSetting("ramFormat", "percent")
                }
                ModeChip {
                  label: "Free"
                  selected: root.ramFormat === "free"
                  onPicked: root.persistSetting("ramFormat", "free")
                }
              }
            }

            // Temperature Unit
            Row {
              width: parent.width
              spacing: Style.space(8)

              Text {
                width: Style.space(48)
                anchors.verticalCenter: parent.verticalCenter
                text: "Unit"
                color: Qt.darker(root.baseColor, 1.4)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Flow {
                width: parent.width - Style.space(56)
                spacing: Style.space(4)

                ModeChip {
                  label: "°C  Celsius"
                  selected: !root.fahrenheit
                  onPicked: root.persistSetting("fahrenheit", false)
                }
                ModeChip {
                  label: "°F  Fahrenheit"
                  selected: root.fahrenheit
                  onPicked: root.persistSetting("fahrenheit", true)
                }
              }
            }

            // Temp Format
            Row {
              width: parent.width
              spacing: Style.space(8)

              Text {
                width: Style.space(48)
                anchors.verticalCenter: parent.verticalCenter
                text: "Temp"
                color: Qt.darker(root.baseColor, 1.4)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Flow {
                width: parent.width - Style.space(56)
                spacing: Style.space(4)

                ModeChip {
                  label: root.fahrenheit ? "45°F" : "45°C"
                  selected: root.tempFormat === "degree-unit"
                  onPicked: root.persistSetting("tempFormat", "degree-unit")
                }
                ModeChip {
                  label: "45°"
                  selected: root.tempFormat === "degree"
                  onPicked: root.persistSetting("tempFormat", "degree")
                }
                ModeChip {
                  label: root.fahrenheit ? "45F" : "45C"
                  selected: root.tempFormat === "unit"
                  onPicked: root.persistSetting("tempFormat", "unit")
                }
                ModeChip {
                  label: "45"
                  selected: root.tempFormat === "bare"
                  onPicked: root.persistSetting("tempFormat", "bare")
                }
              }
            }
          }
        }

        // 2. Primary Telemetry Dials (CPU, RAM, GPU)
        Row {
          width: parent.width
          spacing: Style.space(8)

          Dial {
            id: cpuDial
            width: (parent.width - parent.spacing * 2) / 3
            title: "CPU"
            valueText: hw.cpuPercent >= 0 ? Math.round(hw.cpuPercent) + "%" : "–"
            subText: hw.cpuTempC > 0 ? Model.formatTemp(hw.cpuTempC, root.fahrenheit) : ""
            subTextColor: root.tempColor(hw.cpuTempC)
            ratio: hw.cpuPercent >= 0 ? hw.cpuPercent / 100 : 0
            baseColor: root.baseColor
            hotColor: root.hotColor
            arcColor: root.markColor
            accentColor: Commons.Color.accent
            severity: Model.severity(hw.cpuPercent, root.warnPercent, root.criticalPercent)
            fontFamily: root.fontFamily
          }

          Column {
            width: (parent.width - parent.spacing * 2) / 3
            spacing: Style.space(2)

          Dial {
            id: memDial
            width: parent.width
            title: "RAM"
            valueText: hw.ramView ? Math.round(hw.ramView.percent) + "%" : "–"
            subText: hw.ramView ? (root.ramUsedText + "/" + Model.formatGib(Model.gibFromKib(hw.ramView.totalKib)) + "G") : ""
            subTextColor: root.dimColor
            ratio: hw.ramView ? (root.ramShared ? hw.ramView.cpuKib : hw.ramView.usedKib) / hw.ramView.totalKib : 0
            secondRatio: hw.ramView && root.ramShared ? hw.ramView.gpuKib / hw.ramView.totalKib : 0
            secondColor: root.gpuShareColor
            baseColor: root.baseColor
            hotColor: root.hotColor
            arcColor: root.markColor
            accentColor: Commons.Color.accent
            severity: hw.ramView ? Model.severity(hw.ramView.percent, root.warnPercent, root.criticalPercent) : 0
            fontFamily: root.fontFamily
          }

          Row {
            visible: root.ramShared
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Style.space(8)

            Row {
              spacing: Style.space(3)
              Rectangle { width: Style.space(6); height: width; radius: width / 2; anchors.verticalCenter: parent.verticalCenter; color: Commons.Color.accent }
              Text {
                textFormat: Text.PlainText
                text: "CPU " + (root.ramSplit ? root.ramSplit.cpu : "–") + "G"
                color: root.dimColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }
            Row {
              spacing: Style.space(3)
              Rectangle { width: Style.space(6); height: width; radius: width / 2; anchors.verticalCenter: parent.verticalCenter; color: root.gpuShareColor }
              Text {
                textFormat: Text.PlainText
                text: "GPU " + (root.ramSplit ? root.ramSplit.gpu : "–") + "G"
                color: root.dimColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }
          }
          }

          Dial {
            id: gpuDial
            width: (parent.width - parent.spacing * 2) / 3
            title: "GPU"
            readonly property bool gpuHasCounter: hw.hasGpu && !!(hw.gpuInfo.busyPath || hw.gpuInfo.idlePath
              || hw.gpuInfo.vramTotalPath || hw.gpuIsNvidia)
            readonly property bool tempOnly: hw.hasGpu && !gpuHasCounter
            valueText: hw.hasGpu ? (hw.gpuPercent >= 0 ? Math.round(hw.gpuPercent) + "%" : (hw.gpuVramPercent >= 0 ? Math.round(hw.gpuVramPercent) + "%" : (tempOnly && hw.gpuTempC > 0 ? Model.formatTemp(hw.gpuTempC, root.fahrenheit) : "–"))) : "N/A"
            subText: !tempOnly && hw.hasGpu && hw.gpuTempC > 0 ? Model.formatTemp(hw.gpuTempC, root.fahrenheit) : (hw.hasGpu && hw.gpuWatts >= 0 ? Model.formatWatts(hw.gpuWatts) : "")
            subTextColor: root.tempColor(hw.gpuTempC)
            ratio: tempOnly ? Math.min(1, Math.max(0, (hw.gpuTempC - 30) / Math.max(1, root.criticalTempC - 30))) : (hw.hasGpu ? (hw.gpuPercent >= 0 ? hw.gpuPercent / 100 : (hw.gpuVramPercent >= 0 ? hw.gpuVramPercent / 100 : 0)) : 0)
            baseColor: root.baseColor
            hotColor: root.hotColor
            arcColor: root.markColor
            accentColor: Commons.Color.accent
            severity: tempOnly ? Model.severity(hw.gpuTempC, root.warnTempC, root.criticalTempC) : (hw.hasGpu ? Model.severity(hw.gpuPercent >= 0 ? hw.gpuPercent : hw.gpuVramPercent, root.warnPercent, root.criticalPercent) : 0)
            fontFamily: root.fontFamily
          }
        }

        // 3. CPU Load History Sparkline (60s)
        Rectangle {
          width: parent.width
          implicitHeight: sparklineCol.implicitHeight + Style.space(24)
          color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.04)
          border.color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.10)
          border.width: 1
          radius: Style.cornerRadius

          Column {
            id: sparklineCol
            anchors.fill: parent
            anchors.margins: Style.space(12)
            spacing: Style.space(8)

            Row {
              width: parent.width

              Text {
                textFormat: Text.PlainText
                text: "CPU Load History (60s)"
                color: root.baseColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Item {
                width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth)
                height: 1
              }

              Text {
                textFormat: Text.PlainText
                text: hw.cpuPercent >= 0 ? (Math.round(hw.cpuPercent) + "% current") : "–"
                color: root.warm(root.baseColor, Model.severity(hw.cpuPercent, root.warnPercent, root.criticalPercent))
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }

            Item {
              id: sparklineBox
              width: parent.width
              height: Style.space(55)

              // Background grid lines
              Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                y: parent.height * 0.25
                height: 1
                color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.08)
              }
              Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                y: parent.height * 0.50
                height: 1
                color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.08)
              }
              Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                y: parent.height * 0.75
                height: 1
                color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.08)
              }

              // Sparkline fill area
              Shape {
                anchors.fill: parent
                visible: root.sparklinePoints.length >= 2
                layer.enabled: true
                layer.samples: 4

                ShapePath {
                  strokeWidth: 0
                  strokeColor: "transparent"
                  fillColor: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.18)

                  startX: root.sparklineFirst.x
                  startY: root.sparklineFirst.y

                  PathPolyline {
                    path: root.sparklineFillPoints
                  }
                }
              }

              // Sparkline stroke line
              Shape {
                anchors.fill: parent
                visible: root.sparklinePoints.length >= 2
                layer.enabled: true
                layer.samples: 4

                ShapePath {
                  strokeWidth: Style.space(2)
                  strokeColor: Commons.Color.accent
                  fillColor: "transparent"
                  capStyle: ShapePath.RoundCap
                  joinStyle: ShapePath.RoundJoin

                  startX: root.sparklineFirst.x
                  startY: root.sparklineFirst.y

                  PathPolyline {
                    path: root.sparklinePoints
                  }
                }
              }
            }
          }
        }

        // 4. Processor Topology & Load Average
        Rectangle {
          width: parent.width
          implicitHeight: procCol.implicitHeight + Style.space(24)
          color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.04)
          border.color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.10)
          border.width: 1
          radius: Style.cornerRadius

          Column {
            id: procCol
            anchors.fill: parent
            anchors.margins: Style.space(12)
            spacing: Style.space(10)

            Row {
              width: parent.width
              spacing: Style.space(6)

              Text {
                textFormat: Text.PlainText
                text: ""
                color: Commons.Color.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                anchors.verticalCenter: parent.verticalCenter
              }

              Text {
                textFormat: Text.PlainText
                text: "Processor"
                color: root.baseColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            // Specs
            Row {
              width: parent.width
              spacing: Style.space(16)

              Column {
                width: (parent.width - parent.spacing) / 2
                spacing: Style.spacing.labelGap

                InfoPair {
                  label: "Cores"
                  value: hw.cpuInfo ? (hw.cpuInfo.cores + "C / " + hw.cpuInfo.threads + "T") : "–"
                }
                InfoPair {
                  label: "Avg Clock"
                  value: hw.cpuMhz > 0 ? Model.formatGhz(hw.cpuMhz) : "–"
                }
              }

              Column {
                width: (parent.width - parent.spacing) / 2
                spacing: Style.spacing.labelGap

                InfoPair {
                  label: "Temperature"
                  value: hw.cpuTempC > 0 ? Model.formatTemp(hw.cpuTempC, root.fahrenheit) : "–"
                  valueColor: root.tempColor(hw.cpuTempC)
                }
                InfoPair {
                  label: "Cur Load"
                  value: hw.cpuPercent >= 0 ? Model.formatPercent(hw.cpuPercent) : "–"
                  valueColor: root.warm(root.baseColor, Model.severity(hw.cpuPercent, root.warnPercent, root.criticalPercent))
                }
              }
            }

            // Load average 1m, 5m, 15m
            Column {
              width: parent.width
              spacing: Style.space(6)

              Text {
                textFormat: Text.PlainText
                text: "Load Average (1m · 5m · 15m)"
                color: Qt.darker(root.baseColor, 1.4)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Row {
                width: parent.width
                spacing: Style.space(8)

                readonly property real maxCores: hw.cpuInfo && hw.cpuInfo.threads ? hw.cpuInfo.threads : 8

                LoadMeter {
                  id: lm1
                  width: (parent.width - parent.spacing * 2) / 3
                  period: "1 min"
                  value: hw.load ? hw.load.one : 0
                  maxVal: parent.maxCores
                  baseColor: root.baseColor
                  hotColor: root.markColor
                  fontFamily: root.fontFamily
                }

                LoadMeter {
                  id: lm5
                  width: (parent.width - parent.spacing * 2) / 3
                  period: "5 min"
                  value: hw.load ? hw.load.five : 0
                  maxVal: parent.maxCores
                  baseColor: root.baseColor
                  hotColor: root.markColor
                  fontFamily: root.fontFamily
                }

                LoadMeter {
                  id: lm15
                  width: (parent.width - parent.spacing * 2) / 3
                  period: "15 min"
                  value: hw.load ? hw.load.fifteen : 0
                  maxVal: parent.maxCores
                  baseColor: root.baseColor
                  hotColor: root.markColor
                  fontFamily: root.fontFamily
                }
              }
            }
          }
        }

        // 5. Memory & Swap Breakdown
        Rectangle {
          width: parent.width
          implicitHeight: memCol.implicitHeight + Style.space(24)
          color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.04)
          border.color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.10)
          border.width: 1
          radius: Style.cornerRadius

          Column {
            id: memCol
            anchors.fill: parent
            anchors.margins: Style.space(12)
            spacing: Style.space(10)

            Row {
              width: parent.width
              spacing: Style.space(6)

              Text {
                textFormat: Text.PlainText
                text: ""
                color: Commons.Color.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                anchors.verticalCenter: parent.verticalCenter
              }

              Text {
                textFormat: Text.PlainText
                text: "Memory & Storage Cache"
                color: root.baseColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            // RAM horizontal split progress
            Column {
              width: parent.width
              spacing: Style.space(4)

              Row {
                width: parent.width

                Text {
                  textFormat: Text.PlainText
                  text: "RAM Usage"
                  color: Qt.darker(root.baseColor, 1.4)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                Item {
                  width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth)
                  height: 1
                }

                Text {
                  textFormat: Text.PlainText
                  text: hw.ramView ? (root.ramUsedText + " / " + Model.formatGib(Model.gibFromKib(hw.ramView.totalKib)) + "G (" + Math.round(hw.ramView.percent) + "%)") : "–"
                  color: root.warm(root.baseColor, Model.severity(hw.ramView ? hw.ramView.percent : -1, root.warnPercent, root.criticalPercent))
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }

              Rectangle {
                width: parent.width
                height: Style.space(6)
                radius: height / 2
                color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.12)

                Rectangle {
                  id: ramCpuSegment
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  radius: parent.radius
                  // Settled width, before the animation: the GPU segment below
                  // is positioned against this, not against the animated width
                  // it is still travelling to, so one tick lays out once
                  // instead of the two segments chasing each other.
                  readonly property real settledWidth: hw.ramView && hw.ramView.totalKib > 0 ? Math.max(parent.height, Math.min(parent.width, parent.width * ((root.ramShared ? hw.ramView.cpuKib : hw.ramView.usedKib) / hw.ramView.totalKib))) : 0
                  color: root.warmMark(root.baseColor, Model.severity(hw.ramView ? hw.ramView.percent : -1, root.warnPercent, root.criticalPercent))
                  width: settledWidth
                  Behavior on width { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                }

                // GPU's share of RAM, drawn after the CPU segment.
                Rectangle {
                  visible: root.ramShared && width > 0
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  radius: parent.radius
                  color: root.gpuShareColor
                  x: ramCpuSegment.settledWidth
                  width: hw.ramView && hw.ramView.totalKib > 0 ? Math.min(parent.width - x, parent.width * (hw.ramView.gpuKib / hw.ramView.totalKib)) : 0
                  Behavior on width { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                }
              }
            }

            // Details
            Row {
              width: parent.width
              spacing: Style.space(16)

              Column {
                width: (parent.width - parent.spacing) / 2
                spacing: Style.spacing.labelGap

                InfoPair {
                  label: "Available"
                  value: hw.memory ? (Model.formatGib(Model.gibFromKib(hw.memory.availableKib)) + "G") : "–"
                }
                InfoPair {
                  visible: root.ramShared
                  label: "GPU (shared)"
                  value: root.ramSplit ? (root.ramSplit.gpu + "G") : "–"
                }
                InfoPair {
                  label: "Page Cache"
                  value: hw.memory ? (Model.formatGib(Model.gibFromKib(hw.memory.cachedKib)) + "G") : "–"
                }
              }

              Column {
                width: (parent.width - parent.spacing) / 2
                spacing: Style.spacing.labelGap

                InfoPair {
                  label: "Swap Used"
                  value: hw.memory && hw.memory.swapTotalKib > 0 ? (Model.formatGib(Model.gibFromKib(hw.memory.swapUsedKib)) + "G") : "0G"
                }
                InfoPair {
                  label: "Swap Total"
                  value: hw.memory && hw.memory.swapTotalKib > 0 ? (Model.formatGib(Model.gibFromKib(hw.memory.swapTotalKib)) + "G") : "None"
                }
              }
            }
          }
        }

        // 5b. Top Processes by RAM (only while the panel is open)
        Rectangle {
          width: parent.width
          implicitHeight: topProcCol.implicitHeight + Style.space(24)
          color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.04)
          border.color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.10)
          border.width: 1
          radius: Style.cornerRadius
          visible: root.showTopProcs
          opacity: hw.procTopFailed && hw.topProcs.length === 0 ? 0.7 : 1

          Column {
            id: topProcCol
            anchors.fill: parent
            anchors.margins: Style.space(12)
            spacing: Style.space(8)

            Row {
              width: parent.width
              spacing: Style.space(6)

              Text {
                id: procTopIcon
                textFormat: Text.PlainText
                text: "\uf03a"
                color: Commons.Color.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                anchors.verticalCenter: parent.verticalCenter
              }

              Text {
                textFormat: Text.PlainText
                text: "Top processes"
                color: root.baseColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
              }

              ModeChip {
                id: sortRamChip
                label: "RAM"
                selected: hw.topProcSort === "ram"
                anchors.verticalCenter: parent.verticalCenter
                onPicked: root.persistSetting("topProcSort", "ram")
              }

              ModeChip {
                id: sortCpuChip
                label: "CPU"
                selected: hw.topProcSort === "cpu"
                anchors.verticalCenter: parent.verticalCenter
                onPicked: root.persistSetting("topProcSort", "cpu")
              }

              ModeChip {
                id: sortGpuChip
                label: "GPU"
                visible: hw.hasGpu
                selected: hw.topProcSort === "gpu"
                anchors.verticalCenter: parent.verticalCenter
                onPicked: root.persistSetting("topProcSort", "gpu")
              }

              ModeChip {
                id: groupChip
                label: "Group"
                selected: hw.topProcGroup
                anchors.verticalCenter: parent.verticalCenter
                onPicked: root.persistSetting("topProcGroup", !hw.topProcGroup)
              }

              Item {
                width: Math.max(0, parent.width - procTopIcon.implicitWidth - parent.children[1].implicitWidth - sortRamChip.implicitWidth - sortCpuChip.implicitWidth - (sortGpuChip.visible ? sortGpuChip.implicitWidth + parent.spacing : 0) - groupChip.implicitWidth - procTopStamp.implicitWidth - parent.spacing * 6)
                height: 1
              }

              Text {
                id: procTopStamp
                textFormat: Text.PlainText
                text: {
                  var metric = hw.topProcSort === "gpu" ? "by GPU" : (hw.topProcSort === "cpu" ? "by CPU" : "by RAM")
                  if (hw.procTopTime === "") return metric
                  return metric + " \u00b7 " + hw.procTopTime
                }
                color: Qt.darker(root.baseColor, 1.4)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            Column {
              width: parent.width
              spacing: Style.space(6)
              visible: hw.topProcs.length > 0

              Repeater {
                model: hw.topProcs
                delegate: Column {
                  required property var modelData
                  required property int index

                  width: parent.width
                  spacing: Style.space(3)

                  readonly property int total: hw.topProcs.length
                  readonly property bool sortCpu: hw.topProcSort === "cpu"
                  readonly property bool sortGpu: hw.topProcSort === "gpu"
                  readonly property real topRss: total > 0 ? Math.max(1, hw.topProcs[0].rssKib) : 1
                  readonly property real topCpu: total > 0 ? Math.max(0, hw.topProcs[0].cpu) : 0
                  readonly property real topGpu: total > 0 ? Math.max(0, hw.topProcs[0].gpu || 0) : 0
                  readonly property real topGpuMem: total > 0 ? Math.max(0, hw.topProcs[0].gpuMemKib || 0) : 0
                  readonly property bool useCpuBars: sortCpu && topCpu > 0
                  readonly property real metricVal: sortGpu ? (modelData.gpu || 0) : (sortCpu ? modelData.cpu : modelData.memPct)
                  readonly property real shareD: sortGpu
                    ? (topGpu > 0 ? (modelData.gpu || 0) / Math.max(1, topGpu)
                      : (topGpuMem > 0 ? (modelData.gpuMemKib || 0) / Math.max(1, topGpuMem) : modelData.rssKib / topRss))
                    : (useCpuBars ? modelData.cpu / Math.max(1, topCpu) : modelData.rssKib / topRss)
                  readonly property real rankSev: total > 1 ? (1 - index / (total - 1)) : 1
                  readonly property real combinedSev: Math.max(0.35 + 0.65 * rankSev,
                    Model.severity(metricVal, root.warnPercent, root.criticalPercent))
                  readonly property color sevColor: root.accentMix(combinedSev)

                  Row {
                    width: parent.width
                    spacing: Style.space(6)

                    Text {
                      id: procRank
                      textFormat: Text.PlainText
                      text: (index + 1) + "."
                      color: sevColor
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                      font.bold: true
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    Text {
                      textFormat: Text.PlainText
                      width: Math.max(40, parent.width - procRank.implicitWidth - procFigs.implicitWidth - parent.spacing * 2)
                      elide: Text.ElideRight
                      text: modelData.count > 1 ? (modelData.name + "  \u00b7 " + modelData.count + " processes") : (modelData.name + "  (" + modelData.pid + ")")
                      color: root.baseColor
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    Text {
                      id: procFigs
                      textFormat: Text.PlainText
                      anchors.verticalCenter: parent.verticalCenter
                      text: {
                        if (sortGpu) {
                          var parts = []
                          if (modelData.gpuTag) parts.push(modelData.gpuTag)
                          parts.push("GPU " + Math.round(modelData.gpu || 0) + "%")
                          if ((modelData.gpuMemKib || 0) > 0) {
                            parts.push(Model.formatGib(Model.gibFromKib(modelData.gpuMemKib)) + "G")
                          }
                          return parts.join(" \u00b7 ")
                        }
                        return Model.formatGib(Model.gibFromKib(modelData.rssKib)) + "G \u00b7 CPU " + Math.round(modelData.cpu) + "%"
                      }
                      color: sevColor
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }

                  Rectangle {
                    width: parent.width
                    height: Style.space(5)
                    radius: height / 2
                    color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.12)

                    Rectangle {
                      anchors.left: parent.left
                      anchors.top: parent.top
                      anchors.bottom: parent.bottom
                      radius: parent.radius
                      color: sevColor
                      width: Math.max(parent.height, Math.min(parent.width, parent.width * shareD))
                      Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                    }
                  }
                }
              }
            }

            Text {
              textFormat: Text.PlainText
              visible: hw.topProcs.length === 0
              width: parent.width
              wrapMode: Text.Wrap
              text: hw.procTopFailed ? "Process data unavailable (python3 missing or read failed)." : "Collecting process data\u2026"
              color: Qt.darker(root.baseColor, 1.4)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }
        }

        // 6. Graphics Telemetry Section (if GPU present)
        Rectangle {
          width: parent.width
          implicitHeight: gpuCol.implicitHeight + Style.space(24)
          color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.04)
          border.color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.10)
          border.width: 1
          radius: Style.cornerRadius
          visible: hw.hasGpu && !hw.gpuIsNvidia

          Column {
            id: gpuCol
            anchors.fill: parent
            anchors.margins: Style.space(12)
            spacing: Style.space(10)

            Row {
              width: parent.width
              spacing: Style.space(6)

              Text {
                textFormat: Text.PlainText
                text: "󰾲"
                color: Commons.Color.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                anchors.verticalCenter: parent.verticalCenter
              }

              Text {
                textFormat: Text.PlainText
                text: hw.gpuInfo && hw.gpuInfo.name ? hw.gpuInfo.name : "Graphics Adapter"
                color: root.baseColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.bold: true
                wrapMode: Text.Wrap
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            // VRAM Meter
            Column {
              width: parent.width
              spacing: Style.space(4)
              visible: hw.gpuVramTotalBytes > 0

              Row {
                width: parent.width

                Text {
                  textFormat: Text.PlainText
                  text: hw.gpuMemShared ? "Memory (from system RAM)" : "VRAM"
                  color: Qt.darker(root.baseColor, 1.4)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                Item {
                  width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth)
                  height: 1
                }

                Text {
                  textFormat: Text.PlainText
                  text: hw.gpuVramTotalBytes > 0 ? (Model.formatGib(Model.gibFromBytes(hw.gpuMem.usedBytes)) + " / " + Model.formatGib(Model.gibFromBytes(hw.gpuMem.totalBytes)) + "G (" + Math.round(hw.gpuVramPercent) + "%)") : "–"
                  color: root.warm(root.baseColor, Model.severity(hw.gpuVramPercent, root.warnPercent, root.criticalPercent))
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }

              Rectangle {
                width: parent.width
                height: Style.space(6)
                radius: height / 2
                color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.12)

                Rectangle {
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  radius: parent.radius
                  color: root.warmMark(root.baseColor, Model.severity(hw.gpuVramPercent, root.warnPercent, root.criticalPercent))
                  width: hw.gpuVramPercent >= 0 ? Math.max(parent.height, Math.min(parent.width, parent.width * (hw.gpuVramPercent / 100))) : 0
                  Behavior on width { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                }
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(16)

              Column {
                width: (parent.width - parent.spacing) / 2
                spacing: Style.spacing.labelGap

                InfoPair { label: "Load"; value: hw.gpuPercent >= 0 ? Model.formatPercent(hw.gpuPercent) : "–" }
                InfoPair {
                  label: "Temperature"
                  value: hw.gpuTempC > 0 ? Model.formatTemp(hw.gpuTempC, root.fahrenheit) : "–"
                  valueColor: root.tempColor(hw.gpuTempC)
                }
                InfoPair { label: "Power"; value: hw.gpuWatts >= 0 ? Model.formatWatts(hw.gpuWatts) : "–" }
              }

              Column {
                width: (parent.width - parent.spacing) / 2
                spacing: Style.spacing.labelGap

                InfoPair { label: "Clock"; value: hw.gpuMhz > 0 ? Model.formatGhz(hw.gpuMhz) : "–" }
                InfoPair { label: "Fan"; value: hw.gpuRpm >= 0 ? Model.formatRpm(hw.gpuRpm) : "–" }
                InfoPair { label: "Driver"; value: hw.gpuInfo && hw.gpuInfo.kind ? String(hw.gpuInfo.kind) : "–" }
              }
            }

            // Integrated GPU: the two parts of the Memory figure above.
            Row {
              width: parent.width
              spacing: Style.space(16)
              visible: hw.gpuMemShared

              InfoPair {
                width: (parent.width - parent.spacing) / 2
                label: "Dedicated"
                value: Model.formatGib(Model.gibFromBytes(hw.gpuVramTotalBytes)) + "G"
              }
              InfoPair {
                width: (parent.width - parent.spacing) / 2
                label: "Shared"
                value: Model.formatSharedMemory(hw.gpuGttUsedBytes, hw.gpuGttTotalBytes)
              }
            }
          }
        }

        // 6b. NVIDIA cards: one block per card, all sampled by a single nvidia-smi call
        Repeater {
          model: hw.gpuIsNvidia ? hw.nvidiaGpus : []

          delegate: Rectangle {
            id: card
            required property var modelData
            required property int index
            readonly property var s: hw.nvidiaSamples[index] || null
            readonly property real vramPct: s && s.vramTotalBytes > 0
              ? Model.clamp(100 * s.vramUsedBytes / s.vramTotalBytes, 0, 100) : -1

            width: parent.width
            implicitHeight: cardCol.implicitHeight + Style.space(24)
            color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.04)
            border.color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.10)
            border.width: 1
            radius: Style.cornerRadius

            Column {
              id: cardCol
              anchors.fill: parent
              anchors.margins: Style.space(12)
              spacing: Style.space(10)

              Row {
                width: parent.width
                spacing: Style.space(6)

                Text {
                  textFormat: Text.PlainText
                  text: "󰾲"
                  color: Commons.Color.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  textFormat: Text.PlainText
                  text: card.modelData.name || "Graphics Adapter"
                  color: root.baseColor
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                  wrapMode: Text.Wrap
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              Column {
                width: parent.width
                spacing: Style.space(4)
                visible: card.vramPct >= 0

                Row {
                  width: parent.width

                  Text {
                    textFormat: Text.PlainText
                    text: "VRAM"
                    color: Qt.darker(root.baseColor, 1.4)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }

                  Item {
                    width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth)
                    height: 1
                  }

                  Text {
                    textFormat: Text.PlainText
                    text: card.s ? (Model.formatGib(Model.gibFromBytes(card.s.vramUsedBytes)) + " / " + Model.formatGib(Model.gibFromBytes(card.s.vramTotalBytes)) + "G (" + Math.round(card.vramPct) + "%)") : "–"
                    color: root.warm(root.baseColor, Model.severity(card.vramPct, root.warnPercent, root.criticalPercent))
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }

                Rectangle {
                  width: parent.width
                  height: Style.space(6)
                  radius: height / 2
                  color: Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.12)

                  Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    radius: parent.radius
                    color: root.warmMark(root.baseColor, Model.severity(card.vramPct, root.warnPercent, root.criticalPercent))
                    width: card.vramPct >= 0 ? Math.max(parent.height, Math.min(parent.width, parent.width * (card.vramPct / 100))) : 0
                    Behavior on width { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                  }
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(16)

                Column {
                  width: (parent.width - parent.spacing) / 2
                  spacing: Style.spacing.labelGap

                  InfoPair { label: "Load"; value: card.s && card.s.busy >= 0 ? Model.formatPercent(card.s.busy) : "–" }
                  InfoPair {
                    label: "Temperature"
                    value: card.s && card.s.tempC > 0 ? Model.formatTemp(card.s.tempC, root.fahrenheit) : "–"
                    valueColor: root.tempColor(card.s ? card.s.tempC : -1)
                  }
                }

                Column {
                  width: (parent.width - parent.spacing) / 2
                  spacing: Style.spacing.labelGap

                  InfoPair { label: "Power"; value: card.s && card.s.watts >= 0 ? Model.formatWatts(card.s.watts) : "–" }
                  InfoPair { label: "Driver"; value: "nvidia" }
                }
              }
            }
          }
        }

        // Bottom breathing room spacer to guarantee zero clipping
        Item {
          width: parent.width
          height: Style.space(12)
        }
      }
    }
  }

  // Interactive settings chip
  component ModeChip: Rectangle {
    id: chip
    property string label: ""
    property bool selected: false
    property color activeColor: Commons.Color.accent
    signal picked()

    implicitWidth: chipLabel.implicitWidth + Style.space(12)
    implicitHeight: chipLabel.implicitHeight + Style.space(8)
    radius: Style.cornerRadius
    color: chip.selected ? activeColor : (chipMouse.containsMouse ? Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.12) : Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.06))
    border.color: chip.selected ? activeColor : Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.12)
    border.width: 1

    Behavior on color { ColorAnimation { duration: 140 } }
    Behavior on border.color { ColorAnimation { duration: 140 } }

    scale: chipMouse.pressed ? 0.95 : 1
    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

    Text {
      id: chipLabel
      textFormat: Text.PlainText
      anchors.centerIn: parent
      text: chip.label
      color: chip.selected ? Qt.darker(chip.activeColor, 2.4) : root.baseColor
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: chip.selected
    }

    MouseArea {
      id: chipMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: chip.picked()
    }
  }

  component InfoPair: Row {
    id: infoPairRoot
    property string label: ""
    property string value: ""
    property color valueColor: root.baseColor

    width: parent.width
    spacing: Style.space(8)

    Text {
      textFormat: Text.PlainText
      text: infoPairRoot.label
      color: Qt.darker(root.baseColor, 1.4)
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      font.bold: true
    }

    Item {
      width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth - parent.spacing * 2)
      height: 1
    }

    Text {
      textFormat: Text.PlainText
      text: infoPairRoot.value
      color: infoPairRoot.valueColor
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      Behavior on color { ColorAnimation { duration: 240 } }
    }
  }

  component LoadMeter: Column {
    id: meterRoot
    property string period: ""
    property real value: 0
    property real maxVal: 8
    property color baseColor: Commons.Color.foreground
    property color hotColor: Commons.Color.urgent
    property string fontFamily: Style.font.family

    spacing: Style.space(4)

    Row {
      width: parent.width

      Text {
        textFormat: Text.PlainText
        text: meterRoot.period
        color: Qt.darker(meterRoot.baseColor, 1.4)
        font.family: meterRoot.fontFamily
        font.pixelSize: Style.font.caption
      }

      Item {
        width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth)
        height: 1
      }

      Text {
        textFormat: Text.PlainText
        text: meterRoot.value.toFixed(2)
        color: meterRoot.baseColor
        font.family: meterRoot.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
      }
    }

    Rectangle {
      width: parent.width
      height: Style.space(4)
      radius: height / 2
      color: Qt.rgba(meterRoot.baseColor.r, meterRoot.baseColor.g, meterRoot.baseColor.b, 0.12)

      Rectangle {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        radius: parent.radius
        color: {
          var ratio = meterRoot.maxVal > 0 ? Math.min(1, meterRoot.value / meterRoot.maxVal) : 0
          return Qt.rgba(meterRoot.baseColor.r + (meterRoot.hotColor.r - meterRoot.baseColor.r) * ratio,
                         meterRoot.baseColor.g + (meterRoot.hotColor.g - meterRoot.baseColor.g) * ratio,
                         meterRoot.baseColor.b + (meterRoot.hotColor.b - meterRoot.baseColor.b) * ratio,
                         meterRoot.baseColor.a)
        }
        width: meterRoot.maxVal > 0 ? Math.max(parent.height, Math.min(parent.width, parent.width * Math.min(1, meterRoot.value / meterRoot.maxVal))) : 0
        Behavior on width { NumberAnimation { duration: 240 } }
      }
    }
  }
}
