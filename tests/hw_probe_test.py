#!/usr/bin/env python3
"""Discovery helper: a hung nvidia-smi must not outlive hw-probe.

The panel's watchdog can only signal the Bash helper, so hw-probe bounds its
own NVIDIA child with `timeout -k 1 5`. This test fails if that guard is
deleted: the stub child hangs and the helper never returns.

Run: python3 tests/hw_probe_test.py
"""
import json
import os
import subprocess
import tempfile
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROBE = os.path.join(ROOT, "hw-probe")


class TestNvidiaDiscoveryBound(unittest.TestCase):
    def test_hung_nvidia_smi_is_bounded_and_reaped(self):
        with tempfile.TemporaryDirectory(prefix="hwprobe-stub-") as d:
            pidfile = os.path.join(d, "child.pid")
            stub = os.path.join(d, "nvidia-smi")
            with open(stub, "w") as f:
                f.write("#!/bin/bash\n")
                f.write("echo $$ > '%s'\n" % pidfile)
                f.write("exec sleep 30\n")
            os.chmod(stub, 0o755)

            env = dict(os.environ)
            env["PATH"] = d + os.pathsep + env.get("PATH", "")

            start = time.monotonic()
            try:
                proc = subprocess.run([PROBE], env=env, stdout=subprocess.PIPE,
                                      stderr=subprocess.PIPE, timeout=12)
            except subprocess.TimeoutExpired:
                # Clean up the orphan from a failing (guard-deleted) run.
                self._kill_stub(pidfile)
                self.fail("hw-probe hung on nvidia-smi: the timeout guard is missing")
            elapsed = time.monotonic() - start

            self.assertEqual(proc.returncode, 0,
                             proc.stderr.decode(errors="replace"))
            self.assertLess(elapsed, 9,
                            "hw-probe took %.1fs; nvidia-smi is not bounded" % elapsed)
            # A bound probe is treated as "no NVIDIA cards", not as an error.
            json.loads(proc.stdout.decode())

            # The child must be gone, not merely orphaned and forgotten.
            with open(pidfile) as f:
                child = int(f.read().strip())
            for _ in range(20):
                try:
                    os.kill(child, 0)
                except ProcessLookupError:
                    break
                time.sleep(0.1)
            else:
                os.kill(child, 9)
                self.fail("nvidia-smi child %d survived hw-probe" % child)

    @staticmethod
    def _kill_stub(pidfile):
        try:
            with open(pidfile) as f:
                os.kill(int(f.read().strip()), 9)
        except (OSError, ValueError):
            pass


class TestSharedGpuMemory(unittest.TestCase):
    """hw-probe adds GTT paths only for a card it can prove is an APU.

    Everything it cannot prove is treated as discrete: a false "discrete"
    leaves the readout where it was before shared memory was counted, a false
    "integrated" adds system RAM to a card's own VRAM and charges the RAM
    breakdown a share the GPU never took (henrygd/beszel#2682: an RX 5700 XT
    reports 8 GiB VRAM and 15.4 GiB GTT).

    The classification is driven by the CPU package (/proc/cpuinfo names its
    integrated Radeon graphics) plus the absence of a VRAM vendor on the card
    plus that card being the only vendor-less amdgpu in the tree. Both paths
    the probe reads are redirected through the HW_PROBE_TEST gate, so these
    fixtures never touch the real DRM tree.
    """

    GIB = 1 << 30
    APU_CPUINFO = "model name\t: AMD Ryzen 7 7735HS with Radeon Graphics\n"
    DISCRETE_CPUINFO = "model name\t: AMD Ryzen 7 3700X 8-Core Processor\n"

    def _probe(self, cards, cpuinfo=None, override=None, test_mode=True):
        """Run hw-probe against a fake DRM tree.

        cards is a list of {"vram": bytes, "gtt": bytes, "vendor": bool}.
        """
        with tempfile.TemporaryDirectory(prefix="hwprobedrm") as d:
            for index, card in enumerate(cards):
                dev = os.path.join(d, "card%d" % index, "device")
                os.makedirs(dev)
                files = {"uevent": "DRIVER=amdgpu\n", "gpu_busy_percent": "3\n",
                         "mem_info_vram_total": "%d\n" % card["vram"],
                         "mem_info_vram_used": "1\n",
                         "mem_info_gtt_total": "%d\n" % card["gtt"],
                         "mem_info_gtt_used": "1\n"}
                if card.get("vendor"):
                    files["mem_info_vram_vendor"] = "samsung\n"
                for name, text in files.items():
                    with open(os.path.join(dev, name), "w") as f:
                        f.write(text)
            cpuinfo_path = os.path.join(d, "cpuinfo")
            with open(cpuinfo_path, "w") as f:
                f.write(self.DISCRETE_CPUINFO if cpuinfo is None else cpuinfo)

            env = dict(os.environ)
            env.pop("HW_PROBE_GPU_MEMORY", None)
            if test_mode:
                env["HW_PROBE_TEST"] = "1"
            env["HW_PROBE_DRM_ROOT"] = d
            env["HW_PROBE_CPUINFO"] = cpuinfo_path
            if override is not None:
                env["HW_PROBE_GPU_MEMORY"] = override
            out = subprocess.run([PROBE], env=env, stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, timeout=15, check=True).stdout
            gpus = json.loads(out.decode())["gpus"]
            return [g for g in gpus if g.get("kind") == "amdgpu"]

    def test_apu_reports_gtt(self):
        gpus = self._probe([{"vram": 512 << 20, "gtt": 15 * self.GIB}],
                           cpuinfo=self.APU_CPUINFO)
        self.assertEqual(len(gpus), 1)
        self.assertTrue(gpus[0]["gttTotalPath"].endswith("mem_info_gtt_total"))
        self.assertTrue(gpus[0]["gttUsedPath"].endswith("mem_info_gtt_used"))

    def test_discrete_with_vendor_has_no_gtt(self):
        gpus = self._probe([{"vram": 16 * self.GIB, "gtt": 32 * self.GIB, "vendor": True}],
                           cpuinfo=self.APU_CPUINFO)
        self.assertNotIn("gttTotalPath", gpus[0])

    def test_discrete_without_vendor_and_larger_gtt_is_dedicated(self):
        # RX 5700 XT, the card from henrygd/beszel#2682: 8176 MiB VRAM,
        # 15722 MiB GTT, and no mem_info_vram_vendor. GTT is larger than VRAM
        # and must still not be folded in: the CPU has no integrated graphics.
        gpus = self._probe([{"vram": 8573157376, "gtt": 16486469632}])
        self.assertEqual(len(gpus), 1)
        self.assertNotIn("gttTotalPath", gpus[0])
        self.assertNotIn("gttUsedPath", gpus[0])
        self.assertIn("vramTotalPath", gpus[0])
        self.assertIn("vramUsedPath", gpus[0])

    def test_two_vendorless_cards_are_both_dedicated(self):
        # A hybrid board where the discrete card also reports no vendor: the
        # probe cannot tell which card is the APU, so it claims neither.
        gpus = self._probe([{"vram": 512 << 20, "gtt": 15 * self.GIB},
                            {"vram": 8 * self.GIB, "gtt": 15 * self.GIB}],
                           cpuinfo=self.APU_CPUINFO)
        self.assertEqual(len(gpus), 2)
        for gpu in gpus:
            self.assertNotIn("gttTotalPath", gpu)

    def test_override_forces_integrated(self):
        gpus = self._probe([{"vram": 8 * self.GIB, "gtt": 15 * self.GIB, "vendor": True}],
                           override="integrated")
        self.assertIn("gttTotalPath", gpus[0])

    def test_override_forces_discrete(self):
        gpus = self._probe([{"vram": 512 << 20, "gtt": 15 * self.GIB}],
                           cpuinfo=self.APU_CPUINFO, override="discrete")
        self.assertNotIn("gttTotalPath", gpus[0])

    def test_unknown_override_value_falls_back_to_evidence(self):
        gpus = self._probe([{"vram": 512 << 20, "gtt": 15 * self.GIB}],
                           cpuinfo=self.APU_CPUINFO, override="maybe")
        self.assertIn("gttTotalPath", gpus[0])

    def test_drm_root_is_inert_without_the_test_flag(self):
        # The redirection is a test hook, not a control surface: with the gate
        # closed the probe must scan the real tree, whatever the environment
        # says, so a substituted tree cannot emit /proc/<pid>/root/... paths
        # that pass Model.js's textual allow-list.
        with tempfile.TemporaryDirectory(prefix="hwprobedrm") as d:
            dev = os.path.join(d, "card0", "device")
            os.makedirs(dev)
            with open(os.path.join(dev, "uevent"), "w") as f:
                f.write("DRIVER=amdgpu\n")
            with open(os.path.join(dev, "gpu_busy_percent"), "w") as f:
                f.write("3\n")
            with open(os.path.join(dev, "mem_info_vram_total"), "w") as f:
                f.write("%d\n" % (8 * self.GIB))
            env = dict(os.environ)
            env.pop("HW_PROBE_TEST", None)
            env["HW_PROBE_DRM_ROOT"] = d
            out = subprocess.run([PROBE], env=env, stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, timeout=15, check=True).stdout
            json.loads(out.decode())
            self.assertNotIn(d, out.decode())


class TestInstalledRam(unittest.TestCase):
    def test_installed_bytes_is_a_clean_number_when_reported(self):
        out = subprocess.run([PROBE], capture_output=True, text=True, timeout=30).stdout
        mem = json.loads(out).get("memory")
        # udev DMI data is absent in some containers: only check it when given.
        if mem is not None:
            self.assertIsInstance(mem["installedBytes"], int)
            self.assertGreater(mem["installedBytes"], 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
