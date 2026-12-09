"""DRM engine accounting for both Intel drivers."""

import runpy
import tempfile
import unittest
from pathlib import Path


MODULE = runpy.run_path(str(Path(__file__).resolve().parents[1] / "intel_gpu_load.py"))
busiest_engine = MODULE["busiest_engine"]
read_client = MODULE["read_client"]
snapshot = MODULE["snapshot"]
PCI_SLOT = "0000:00:02.0"
I915 = f"""drm-driver: i915
drm-pdev: {PCI_SLOT}
drm-client-id: 7
drm-engine-render: 100 ns
drm-engine-capacity-video: 2
drm-engine-video: 400 ns
"""


class TestIntelGpuLoad(unittest.TestCase):
    def test_client_ids_are_deduplicated_and_other_cards_are_ignored(self):
        with tempfile.TemporaryDirectory() as temp:
            proc = Path(temp)
            for pid, payload in [(123, I915), (456, I915),
                                 (789, I915.replace(PCI_SLOT, "0000:01:00.0"))]:
                base = proc / str(pid)
                (base / "fd").mkdir(parents=True)
                (base / "fdinfo").mkdir()
                (base / "fd" / "4").symlink_to("/dev/dri/renderD128")
                (base / "fdinfo" / "4").write_text(payload, encoding="utf-8")
            clients = snapshot("i915", PCI_SLOT, {"/dev/dri/renderD128"}, proc)
        self.assertEqual(clients, {"7": {"render": (100, None, 1),
                                         "video": (400, None, 2)}})

    def test_i915_aggregates_clients_and_normalizes_engine_capacity(self):
        previous = {"7": {"render": (10, None, 1), "video": (40, None, 2)},
                    "8": {"video": (20, None, 2)}}
        current = {"7": {"render": (70, None, 1), "video": (140, None, 2)},
                   "8": {"video": (80, None, 2)}}
        # Render is at 60%. The two video engines together are at 80%.
        self.assertEqual(busiest_engine(previous, current, 100), 80)

    def test_xe_uses_gpu_cycles_as_the_denominator(self):
        with tempfile.TemporaryDirectory() as temp:
            info = Path(temp) / "fdinfo"
            template = f"""drm-driver: xe
drm-pdev: {PCI_SLOT}
drm-client-id: 7
drm-cycles-vcs: {{busy}}
drm-total-cycles-vcs: {{total}}
drm-engine-capacity-vcs: 2
"""
            info.write_text(template.format(busy=100, total=1000), encoding="utf-8")
            old_id, old = read_client(info, "xe", PCI_SLOT)
            info.write_text(template.format(busy=160, total=1100), encoding="utf-8")
            new_id, new = read_client(info, "xe", PCI_SLOT)
        self.assertEqual(busiest_engine({old_id: old}, {new_id: new}, 999), 30)

    def test_new_and_nonmonotonic_counters_do_not_count_old_work(self):
        previous = {"7": {"render": (100, None, 1)}}
        current = {"7": {"render": (80, None, 1)}, "8": {"render": (500, None, 1)}}
        self.assertEqual(busiest_engine({}, current, 100), -1)
        self.assertEqual(busiest_engine(previous, current, 100), 0)
        self.assertEqual(current["7"]["render"][0], 100)
        following = {"7": {"render": (110, None, 1)}}
        self.assertEqual(busiest_engine(current, following, 100), 10)


if __name__ == "__main__":
    unittest.main()
