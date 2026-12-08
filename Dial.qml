import QtQuick
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons

// A 270-degree circular arc dial based on the SpeedTestOverlay pattern.
// Used in the system panel for CPU, GPU, and RAM readouts.
Item {
  id: root

  property string label: ""
  property string title: ""
  property real value: 0
  property real max: 100
  property real ratio: -1
  property string valueText: ""
  property string subText: ""
  // Continuous 0..1, exactly as Model.severity returns it. As an `int` this
  // truncated: 0.99 became 0 (unremarkable) and the >= 2 critical branch could
  // never be reached from a reading at all.
  property real severity: 0
  readonly property bool critical: severity >= 1
  property color baseColor: Commons.Color.foreground
  property color accentColor: Commons.Color.accent
  property color hotColor: Commons.Color.urgent
  // The arc is a graphical mark and its figure is text, so they may need
  // different ends of the same ramp. Default: one colour, as before.
  property color arcColor: root.valueColor
  property color valueColor: {
    if (critical) return hotColor
    if (severity > 0) return Qt.rgba(baseColor.r + (hotColor.r - baseColor.r) * 0.6 * severity,
                                     baseColor.g + (hotColor.g - baseColor.g) * 0.6 * severity,
                                     baseColor.b + (hotColor.b - baseColor.b) * 0.6 * severity,
                                     baseColor.a)
    return accentColor
  }
  property color subTextColor: Qt.darker(baseColor, 1.4)
  property color trackColor: Qt.rgba(baseColor.r, baseColor.g, baseColor.b, 0.14)
  property real diameter: Style.space(108)
  property real arcWidth: Math.max(3, Style.space(4))
  // Optional second segment (e.g. the GPU's share of RAM): a fraction of the
  // full scale drawn after the main arc in its own colour.
  property real secondRatio: 0
  property color secondColor: "transparent"
  property string fontFamily: Style.font.family

  readonly property string displayTitle: title !== "" ? title : label
  readonly property real fraction: ratio >= 0 ? Math.max(0, Math.min(1, ratio)) : (max > 0 ? Math.max(0, Math.min(1, value / max)) : 0)
  readonly property real secondFraction: Math.max(0, Math.min(1 - fraction, secondRatio))
  readonly property bool arcVisible: fraction > 0.004

  // 0° is 3 o'clock, increasing clockwise
  readonly property real dialStart: 135
  readonly property real dialSweep: 270
  readonly property real arcRadius: Math.max(1, (diameter / 2) - arcWidth)

  width: diameter
  height: diameter
  implicitWidth: diameter
  implicitHeight: diameter

  Shape {
    anchors.fill: parent
    preferredRendererType: Shape.CurveRenderer

    // Track: the full scale background arc
    ShapePath {
      strokeWidth: root.arcWidth
      strokeColor: root.trackColor
      fillColor: "transparent"
      capStyle: ShapePath.RoundCap

      PathAngleArc {
        centerX: root.width / 2
        centerY: root.height / 2
        radiusX: root.arcRadius
        radiusY: root.arcRadius
        startAngle: root.dialStart
        sweepAngle: root.dialSweep
      }
    }

    // Under-glow for the active value arc
    ShapePath {
      strokeWidth: root.arcWidth * 2.5
      strokeColor: root.arcVisible ? Qt.rgba(root.valueColor.r, root.valueColor.g, root.valueColor.b, 0.18) : "transparent"
      fillColor: "transparent"
      capStyle: ShapePath.RoundCap

      PathAngleArc {
        centerX: root.width / 2
        centerY: root.height / 2
        radiusX: root.arcRadius
        radiusY: root.arcRadius
        startAngle: root.dialStart
        sweepAngle: root.dialSweep * root.fraction
      }
    }

    // Value Arc
    ShapePath {
      strokeWidth: root.arcWidth
      strokeColor: root.arcVisible ? root.arcColor : "transparent"
      fillColor: "transparent"
      capStyle: ShapePath.RoundCap

      PathAngleArc {
        centerX: root.width / 2
        centerY: root.height / 2
        radiusX: root.arcRadius
        radiusY: root.arcRadius
        startAngle: root.dialStart
        sweepAngle: root.dialSweep * root.fraction
      }
    }
  }

  Shape {
    anchors.fill: parent
    visible: root.secondFraction > 0.004
    preferredRendererType: Shape.CurveRenderer

    ShapePath {
      strokeWidth: root.arcWidth
      strokeColor: root.secondColor
      fillColor: "transparent"
      capStyle: ShapePath.FlatCap

      PathAngleArc {
        centerX: root.width / 2
        centerY: root.height / 2
        radiusX: root.arcRadius
        radiusY: root.arcRadius
        startAngle: root.dialStart + root.dialSweep * root.fraction
        sweepAngle: root.dialSweep * root.secondFraction
      }
    }
  }

  Column {
    anchors.centerIn: parent
    spacing: Style.space(1)

    Text {
      textFormat: Text.PlainText
      anchors.horizontalCenter: parent.horizontalCenter
      text: root.displayTitle.toUpperCase()
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: true
      font.letterSpacing: 1.1
      color: Qt.darker(root.baseColor, 1.4)
    }

    Text {
      textFormat: Text.PlainText
      anchors.horizontalCenter: parent.horizontalCenter
      text: root.valueText !== "" ? root.valueText : (root.fraction >= 0 ? Math.round(root.fraction * 100) + "%" : "–")
      font.family: root.fontFamily
      font.pixelSize: Style.font.title
      font.bold: true
      // A shape, not a colour: the critical state has to survive a hot end that
      // lands on the surface, and on this card it has to survive the arc too.
      font.underline: root.critical
      color: root.valueColor
      Behavior on color { ColorAnimation { duration: 240 } }
    }

    Text {
      visible: root.subText !== ""
      textFormat: Text.PlainText
      anchors.horizontalCenter: parent.horizontalCenter
      text: root.subText
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: true
      color: root.subTextColor
      Behavior on color { ColorAnimation { duration: 240 } }
    }
  }
}
