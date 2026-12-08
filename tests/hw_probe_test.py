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
    """hw-probe adds GTT paths for an integrated amdgpu, never for a discrete card."""

    GIB = 1 << 30

    def _probe(self, vram, gtt, vendor):
        with tempfile.TemporaryDirectory(prefix="hwprobedrm") as d:
            dev = os.path.join(d, "card0", "device")
            os.makedirs(dev)
            files = {"uevent": "DRIVER=amdgpu\n", "gpu_busy_percent": "3\n",
                     "mem_info_vram_total": "%d\n" % vram, "mem_info_vram_used": "1\n",
                     "mem_info_gtt_total": "%d\n" % gtt, "mem_info_gtt_used": "1\n"}
            if vendor:
                files["mem_info_vram_vendor"] = "samsung\n"
            for name, text in files.items():
                with open(os.path.join(dev, name), "w") as f:
                    f.write(text)
            env = dict(os.environ, HW_PROBE_DRM_ROOT=d)
            out = subprocess.run([PROBE], env=env, stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, timeout=15, check=True).stdout
            gpus = json.loads(out.decode())["gpus"]
            return [g for g in gpus if g.get("kind") == "amdgpu"][0]

    def test_apu_reports_gtt(self):
        g = self._probe(2 * self.GIB, 52 * self.GIB, vendor=False)
        self.assertTrue(g["gttTotalPath"].endswith("mem_info_gtt_total"))
        self.assertTrue(g["gttUsedPath"].endswith("mem_info_gtt_used"))

    def test_discrete_with_vendor_has_no_gtt(self):
        g = self._probe(16 * self.GIB, 32 * self.GIB, vendor=True)
        self.assertNotIn("gttTotalPath", g)

    def test_discrete_without_vendor_and_gtt_not_larger_has_no_gtt(self):
        g = self._probe(8 * self.GIB, 8 * self.GIB, vendor=False)
        self.assertNotIn("gttTotalPath", g)
        self.assertIn("vramTotalPath", g)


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
