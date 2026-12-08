#!/usr/bin/env python3
"""Floor split: text reads at 4.5:1, the gauge at 3:1.

A contrast floor that lives only in a QML property is one edit away from being
undone: re-point the figure at the gauge's colour and every contrast ratio in
the JS tests still passes, because those tests exercise Model.legibleHot, not
the call site. These guards read the sources and assert the wiring, so the
regression that matters — the figure falling back to the 3:1 end, i.e. this
plugin's original defect at a new floor — fails the suite by name.

The rule, from the report that produced it:

  text (figure + its unit, temperature figure, mode label, glyph, rule)  4.5:1
  the gauge fill and border (a graphical mark)                            3:1

Run: python3 tests/floor_split_test.py
"""
import os
import re
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)


def read(name):
    with open(os.path.join(ROOT, name), encoding="utf-8") as handle:
        return handle.read()


def block(source, start, length=900):
    """The source from `start` to `length` chars later, or to the next blank
    line at the same indent — enough to see one property's wiring, not the
    whole file."""
    index = source.index(start)
    return source[index:index + length]


class WidgetFloorSplit(unittest.TestCase):
    def setUp(self):
        self.widget = read("Widget.qml")

    def test_floors_are_declared_at_the_family_values(self):
        self.assertIn("readonly property real textFloor: 4.5", self.widget,
                      "Widget.qml must declare the text floor as 4.5")
        self.assertIn("readonly property real markFloor: 3", self.widget,
                      "Widget.qml must declare the gauge floor as 3")

    def test_figure_end_is_derived_with_the_text_floor(self):
        self.assertIn("readonly property color hot: hotEnd(textFloor)", self.widget,
                      "the text end (`hot`) must be derived with textFloor, not markFloor")

    def test_the_figure_is_text_and_uses_the_text_end(self):
        value = block(self.widget, "id: valueText", 700)
        self.assertIn("root.warm(", value,
                      "the figure must use warm() (text end)")
        self.assertNotIn("warmMark", value,
                         "the figure must NOT use warmMark(): that is the gauge's 3:1 end")
        self.assertIn("root.tempColor(", value,
                      "a temperature figure must use tempColor() (text end)")
        self.assertNotIn("tempMarkColor", value,
                         "a temperature figure must NOT use tempMarkColor()")

    def test_temperature_figure_uses_the_text_end(self):
        temp = block(self.widget, "text: group.cellData.temp", 400)
        self.assertIn("root.tempColor(", temp, "the temperature figure must use tempColor()")
        self.assertNotIn("tempMarkColor", temp,
                         "the temperature figure must NOT use tempMarkColor()")

    def test_mode_label_is_text_and_is_clamped_to_the_text_floor(self):
        self.assertIn("text: group.cellData.label", self.widget)
        self.assertIn("color: root.dim", block(self.widget, "text: group.cellData.label", 300))
        dim = block(self.widget, "readonly property color dim:", 500)
        self.assertIn("textFloor", dim,
                      "dim (the mode label) must be clamped to the text floor")

    def test_gauge_is_the_only_mark_floor_colour(self):
        fill = block(self.widget, "fillColor:", 200)
        self.assertTrue("warmMark(" in fill or "tempMarkColor(" in fill,
                        "the gauge fill must use the mark end")
        lines = [line.strip() for line in self.widget.splitlines()
                 if re.search(r"root\.(?:warmMark|tempMarkColor)\(", line)]
        self.assertEqual(len(lines), 1,
                         "the gauge fill is the only mark-floor colour in Widget.qml; "
                         f"found {len(lines)}: {lines}")
        self.assertTrue(lines[0].startswith("fillColor:"),
                        f"the one mark-floor colour must be the gauge fill, not {lines[0][:60]}")


class PanelFloorSplit(unittest.TestCase):
    def setUp(self):
        self.panel = read("SystemPanel.qml")
        self.dial = read("Dial.qml")

    def test_panel_floors(self):
        self.assertIn("readonly property real textFloor: 4.5", self.panel)
        self.assertIn("readonly property real markFloor: 3", self.panel)
        self.assertIn("readonly property color hotColor: hotEnd(textFloor)", self.panel)
        self.assertIn("readonly property color markColor: hotEnd(markFloor)", self.panel)

    def test_fills_and_arcs_use_the_mark_floor(self):
        self.assertEqual(self.panel.count("hotColor: root.markColor"), 3,
                         "the three LoadMeter fills take the mark floor")
        self.assertEqual(self.panel.count("arcColor: root.markColor"), 3,
                         "the three Dial arcs take the mark floor")
        self.assertGreaterEqual(self.panel.count("root.warmMark(root.baseColor"), 3,
                                "the panel's filled segments climb to the mark floor")

    def test_dial_arc_is_separate_from_its_figure(self):
        self.assertIn("property color arcColor:", self.dial)
        self.assertIn("strokeColor: root.arcVisible ? root.arcColor", self.dial,
                      "the arc must be drawn in arcColor, so its figure can keep the text floor")
        self.assertIn("color: root.valueColor", self.dial,
                      "the dial's value text keeps valueColor (text end)")


if __name__ == "__main__":
    unittest.main()
