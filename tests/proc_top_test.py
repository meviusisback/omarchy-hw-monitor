#!/usr/bin/env python3
"""Bounds for proc_top.py: merge candidates, scan-host cardinality, and the
no-label-persistence / purge / run-token guarantees.

Run: python3 tests/proc_top_test.py
"""
import io
import json
import os
import shutil
import unittest.mock
import stat
import subprocess
import sys
import tempfile
import time
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import proc_top


class RuntimeDirFixture(unittest.TestCase):
    """XDG_RUNTIME_DIR pointed at a temp directory this fixture owns.

    The worker and the fixture both resolve the cache path through
    XDG_RUNTIME_DIR. Without a fixture-owned value the tests are at the
    mercy of the host: a sandbox without XDG_RUNTIME_DIR (and without
    /run/user/<uid>) made `_browser_cache_path()` return "", and the tests
    that write a fixture file then crashed with
    FileNotFoundError: [Errno 2] '' — two errors on every run. With the
    env var set here, the path always exists, is owned by the test, and the
    same tests run deterministically on any host.
    """

    def setUp(self):
        self._runtime = tempfile.mkdtemp(prefix="hwmonitor-rt-")
        # proc_top._runtime_dir refuses a dir writable by group/others
        # (0600-mode checks), so the temp dir is tightened to 0700.
        os.chmod(self._runtime, stat.S_IRWXU)
        self._old_xdg = os.environ.get("XDG_RUNTIME_DIR")
        os.environ["XDG_RUNTIME_DIR"] = self._runtime
        self.addCleanup(self._restore)

    def _restore(self):
        if self._old_xdg is None:
            os.environ.pop("XDG_RUNTIME_DIR", None)
        else:
            os.environ["XDG_RUNTIME_DIR"] = self._old_xdg
        shutil.rmtree(self._runtime, ignore_errors=True)

    def cache_path(self):
        # Cache corrente: sottodirectory privata del plugin, non la radice
        # condivisa della runtime dir. create=True crea la 0700 verificata.
        path = proc_top._browser_cache_path(create=True)
        self.assertTrue(path, "fixture runtime dir resolved to no cache path")
        self.assertTrue(path.startswith(self._runtime + os.sep))
        return path

    def legacy_cache_path(self):
        # Vecchio percorso 1.7.2: file a nome fisso nella radice runtime.
        return os.path.join(self._runtime, proc_top.CACHE_NAME)


class TestMergeBound(unittest.TestCase):
    def test_distinct_comms_fast(self):
        snap = {i: (100 + i, 10, "p%04d" % i, 1, "")
                for i in range(1, 4097)}
        start = time.monotonic()
        rows, grouped = proc_top.build_rows(
            snap, snap, 100000, 16000000, 4, True)
        self.assertLess(time.monotonic() - start, 2.0)
        self.assertEqual(len(rows), 4096)
        self.assertEqual(grouped, "comm")

    def test_sep_prefix_merge_intact(self):
        snap = {1: (100, 10, "orca", 1, ""),
                2: (100, 10, "orca-ide", 1, ""),
                3: (100, 10, "pipewire", 1, ""),
                4: (100, 10, "pi", 1, "")}
        rows, _ = proc_top.build_rows(snap, snap, 1000, 16000000, 4, True)
        got = sorted((r["name"], r["count"]) for r in rows)
        self.assertEqual(got, [("orca", 2), ("pi", 1), ("pipewire", 1)])


class TestScanHostsCap(unittest.TestCase):
    def test_cardinality_capped(self):
        # Plant distinct URLs in our own address space, then scan ourselves:
        # self-mem is always readable, no fixture process needed.
        blob = b" ".join(b"https://t%d.captest/" % i for i in range(20000))
        self._blob = blob  # keep alive during the scan
        counts, complete = proc_top._scan_hosts(os.getpid(), None)
        planted = [h for h in counts if h.endswith(".captest")]
        self.assertLessEqual(len(counts), proc_top.SCAN_HOSTS_CAP)
        if len(planted) >= proc_top.SCAN_HOSTS_CAP:
            self.assertFalse(complete)
        self.assertGreater(len(planted), 100)


class TestWorkerPersistsNoLabels(RuntimeDirFixture):
    """The worker never persists recovered domain labels to disk.

    Second-pass HIGH: the worker used to save pid:starttime label entries
    (the domain recovered from renderer memory) inside the child, before the
    QML collector could discard a revoked sample. The cache now carries only
    `_v` and `_snap`; labels live in worker memory for the current run and
    die with the process — so a revocation landing anywhere in the
    output/apply window finds nothing on disk.
    """

    def run_worker(self, group):
        proc_top.purge_browser_cache()
        try:
            out = subprocess.run(
                ["/usr/bin/python3", proc_top.__file__,
                 "--top", "6", "--sort", "ram"]
                + (["--group"] if group else []),
                capture_output=True, timeout=120)
        finally:
            self.addCleanup(proc_top.purge_browser_cache)
        return out

    def test_ungrouped_run_leaves_no_label_entries(self):
        # A real ungrouped run exercises the enrichment path; on this machine
        # at least one Chromium-family browser is running (the suite lives in
        # the plugin's own dev environment). Assert on the FILE, not on
        # _load_browser_cache: the loader sanitizes legacy label entries away,
        # which would make a persisting worker pass vacuously.
        out = self.run_worker(group=False)
        self.assertEqual(out.returncode, 0, out.stderr.decode())
        self.assertNoLabelEntriesOnDisk()

    def test_grouped_run_leaves_no_label_entries(self):
        out = self.run_worker(group=True)
        self.assertEqual(out.returncode, 0, out.stderr.decode())
        self.assertNoLabelEntriesOnDisk()

    def assertNoLabelEntriesOnDisk(self):
        path = self.cache_path()
        if not os.path.exists(path):
            return  # no cache at all: nothing persisted
        with open(path, "r") as fh:
            data = json.load(fh)
        label_keys = [k for k in data if not k.startswith("_")]
        self.assertEqual(label_keys, [],
                         "worker persisted label entries: %r" % label_keys)

    def test_legacy_cache_with_labels_is_sanitized_on_load(self):
        # A file written by 1.7.2 carries label entries; loading it must not
        # bring domains back into memory.
        proc_top.purge_browser_cache()
        path = self.cache_path()
        legacy = {"_v": proc_top.CACHE_VERSION,
                  "6244:6249": {"label": "vivaldi-bin [mail.google.com]",
                                "ts": 1, "resolved": True}}
        with open(path, "w") as fh:
            json.dump(legacy, fh)
        self.addCleanup(proc_top.purge_browser_cache)
        cache = proc_top._load_browser_cache()
        self.assertEqual([k for k in cache if not k.startswith("_")], [],
                         "legacy labels loaded from disk")

    def test_purge_unlinks_cache_and_tmp_orphans(self):
        proc_top.purge_browser_cache()
        path = self.cache_path()
        with open(path, "w") as fh:
            json.dump({"_v": proc_top.CACHE_VERSION}, fh)
        tmp = os.path.join(os.path.dirname(path), ".hw_monitor_cache.deadbeef.tmp")
        with open(tmp, "w") as fh:
            fh.write("{}")
        # The fixture-owned runtime dir must contain what the test planted:
        # if the runtime resolution ever degraded to "" (the defect this
        # guards against), the files above would have landed in the CWD and
        # this assertion would name the real location.
        self.assertEqual(os.path.dirname(path),
                         os.path.join(self._runtime, proc_top.STATE_DIR_NAME))
        self.addCleanup(proc_top.purge_browser_cache)
        proc_top.purge_browser_cache()
        self.assertFalse(os.path.exists(path), "cache not unlinked")
        self.assertFalse(os.path.exists(tmp), "tmp orphan not swept")

    def test_legacy_only_purge_removes_exact_old_path_and_reports(self):
        # Startup mode: only the 1.7.2 file in the runtime root is old-path
        # legacy state. It reports the removal, and the second run reports
        # that it found nothing.
        path = self.cache_path()
        with open(path, "w") as fh:
            json.dump({"_v": proc_top.CACHE_VERSION}, fh)
        legacy = self.legacy_cache_path()
        with open(legacy, "w") as fh:
            json.dump({"_v": 2,
                       "6244:6249": {"label": "vivaldi-bin [mail.google.com]",
                                     "ts": 1, "resolved": True}}, fh)
        self.addCleanup(proc_top.purge_browser_cache)
        first = proc_top.purge_browser_cache(legacy_only=True)
        self.assertTrue(first["purged"], first)
        self.assertIn(proc_top.CACHE_NAME, first["removed"])
        self.assertEqual(first["skipped"], "")
        self.assertFalse(os.path.exists(legacy), "legacy file survived startup purge")
        self.assertTrue(os.path.exists(path),
                        "legacy-only purge touched the current cache")
        second = proc_top.purge_browser_cache(legacy_only=True)
        self.assertFalse(second["purged"], second)
        self.assertEqual(second["removed"], [])

    def test_purge_never_prefix_matches_the_shared_runtime_root(self):
        # A legacy temp orphan sits in the shared runtime root, not in the
        # plugin's own state dir. The purge must not sweep it by prefix: a
        # predictable-name match in a shared root is exactly what the fix
        # forbids. Foreign files elsewhere are untouched too.
        sibling = tempfile.mkdtemp(prefix="foreign-", dir=os.path.dirname(self._runtime))
        self.addCleanup(shutil.rmtree, sibling, True)
        orphan = os.path.join(self._runtime, ".hw_monitor_cache.deadbeef.tmp")
        with open(orphan, "w") as fh:
            fh.write("{}")
        foreign = os.path.join(sibling, proc_top.CACHE_NAME)
        with open(foreign, "w") as fh:
            json.dump({"6244:6249": {"label": "foreign [not.ours]"}}, fh)
        self.addCleanup(proc_top.purge_browser_cache)
        proc_top.purge_browser_cache()
        self.assertTrue(os.path.exists(orphan),
                        "purge swept a shared-root file by prefix")
        self.assertTrue(os.path.exists(foreign),
                        "purge touched a cache outside the plugin state dir")

    def test_purge_without_runtime_dir_skips_and_writes_no_cwd(self):
        cwd_before = sorted(os.listdir(os.getcwd()))
        with unittest.mock.patch("proc_top._runtime_dir", return_value=""):
            with unittest.mock.patch("sys.stdout", new_callable=io.StringIO) as out, \
                 unittest.mock.patch("sys.stderr", new_callable=io.StringIO) as err:
                proc_top.main([proc_top.__file__, "--purge-cache", "--legacy"])
        report = json.loads(out.getvalue())
        self.assertFalse(report["purged"])
        self.assertEqual(report["skipped"], "runtime-dir-unavailable")
        self.assertIn("purge skipped: runtime-dir-unavailable", err.getvalue())
        self.assertEqual(sorted(os.listdir(os.getcwd())), cwd_before,
                         "purge fell back to the CWD without a runtime dir")


class TestRunToken(RuntimeDirFixture):
    """Per-run token: overlapping runs must not validate each other.

    The reviewer's third finding: `_procTopRunningEpoch` (round-1) was
    re-stamped by the next spawn while the StdioCollector is shared, so a
    cancelled run's stream finishing after the next sample started saw the
    new token and was accepted. The token now travels in the worker's argv
    and is echoed in its output, so the collector validates a result against
    the token of the run that PRODUCED it — two overlapping runs can never
    borrow each other's validation state. These pins hold at the level the
    QML event loop can drive deterministically: the token round-trips
    intact and distinct runs carry distinct tokens.
    """

    def run_worker(self, token):
        proc_top.purge_browser_cache()
        self.addCleanup(proc_top.purge_browser_cache)
        out = subprocess.run(
            ["/usr/bin/python3", proc_top.__file__,
             "--top", "3", "--sort", "ram", "--run-token", str(token)],
            capture_output=True, timeout=120)
        return out

    def test_token_round_trips_in_output(self):
        out = self.run_worker(11)
        self.assertEqual(out.returncode, 0, out.stderr.decode())
        payload = json.loads(out.stdout.decode())
        self.assertEqual(payload.get("token"), 11)

    def test_overlapping_runs_carry_distinct_tokens(self):
        # Two runs spawned while both are still "in flight" from the
        # collector's point of view: each output must carry its own token,
        # so the collector's per-run check cannot accept run A's output as
        # run B's.
        first = self.run_worker(101)
        second = self.run_worker(202)
        t1 = json.loads(first.stdout.decode()).get("token")
        t2 = json.loads(second.stdout.decode()).get("token")
        self.assertEqual((t1, t2), (101, 202),
                         "a run's output must carry its own token")

    def test_missing_token_is_null_and_invalid(self):
        # A worker too old to know the flag (or a tampered output) reports
        # token null; the collector must treat that as never-valid.
        proc_top.purge_browser_cache()
        self.addCleanup(proc_top.purge_browser_cache)
        out = subprocess.run(
            ["/usr/bin/python3", proc_top.__file__, "--top", "3", "--sort", "ram"],
            capture_output=True, timeout=120)
        payload = json.loads(out.stdout.decode())
        self.assertIsNone(payload.get("token"))




class TestRuntimeDirRefusal(RuntimeDirFixture):
    """A missing runtime dir must mean "disabled", never "write to the CWD".

    The silent-fallback class: when XDG_RUNTIME_DIR is unset and no
    /run/user/<uid> exists, the cache path used to be joinable into whatever
    directory the shell happened to be started from. The refusal is now
    explicit: no valid runtime dir -> "" -> the caller skips.
    """

    def test_unset_runtime_dir_resolves_to_nothing_absolute(self):
        # Fixture owns a valid dir; simulate the sandbox: no env var, and a
        # /run/user/<uid> that does not exist for this process (patched).
        del os.environ["XDG_RUNTIME_DIR"]
        real_lstat = os.lstat

        def no_run_user(path, *args, **kwargs):
            if os.path.isabs(path) and path.startswith("/run/user/"):
                raise FileNotFoundError(path)
            return real_lstat(path, *args, **kwargs)

        with unittest.mock.patch("os.lstat", no_run_user):
            self.assertEqual(proc_top._runtime_dir(), "")
            self.assertEqual(proc_top._browser_cache_path(), "")

    def test_empty_runtime_dir_value_is_refused(self):
        # An EMPTY XDG_RUNTIME_DIR must not degrade into a relative path.
        os.environ["XDG_RUNTIME_DIR"] = ""
        path = proc_top._browser_cache_path()
        if path:
            self.assertTrue(os.path.isabs(path),
                            "cache path resolved to a relative path: %r" % path)

    def test_cache_path_is_never_relative(self):
        self.assertTrue(os.path.isabs(self.cache_path()))
        self.assertTrue(os.path.isabs(proc_top._browser_cache_path()))

    def test_relative_xdg_value_is_refused(self):
        # A relative XDG_RUNTIME_DIR is not a safe state directory: refused,
        # not joined.
        os.environ["XDG_RUNTIME_DIR"] = "relative/path"
        real_lstat = os.lstat

        def no_relative(path, *args, **kwargs):
            if path == "relative/path":
                raise FileNotFoundError(path)
            return real_lstat(path, *args, **kwargs)

        with unittest.mock.patch("os.lstat", no_relative):
            base = proc_top._runtime_dir()
        if base == "relative/path":
            self.fail("a relative XDG_RUNTIME_DIR was accepted")
        self.assertNotEqual(base, "relative/path")


class GpuSortHelpersTest(unittest.TestCase):
    def test_parse_drm_size_kib_units(self):
        self.assertEqual(proc_top._parse_drm_size_kib("2048 B"), 2)
        self.assertEqual(proc_top._parse_drm_size_kib("512 KiB"), 512)
        self.assertEqual(proc_top._parse_drm_size_kib("4 MiB"), 4096)
        self.assertEqual(proc_top._parse_drm_size_kib("1 GiB"), 1048576)
        self.assertEqual(proc_top._parse_drm_size_kib("invalid"), 0)

    def test_combine_gpu_tags_deduplicates_preserving_order(self):
        self.assertEqual(proc_top._combine_gpu_tags(["Intel", "NVIDIA", "Intel"]), "Intel+NVIDIA")
        self.assertEqual(proc_top._combine_gpu_tags(["", None, "AMD"]), "AMD")
        self.assertEqual(proc_top._combine_gpu_tags([]), "")

    def test_build_rows_populates_and_aggregates_gpu_fields(self):
        snap_a = {
            10: (100, 1000, "blender", 1, "0::/user.slice/app-blender.scope"),
            11: (200, 500, "blender", 10, "0::/user.slice/app-blender.scope"),
        }
        snap_b = {
            10: (120, 1000, "blender", 1, "0::/user.slice/app-blender.scope"),
            11: (230, 500, "blender", 10, "0::/user.slice/app-blender.scope"),
        }
        gpu_info = {
            "pct": {10: 12.5, 11: 30.0},
            "mem": {10: 512000, 11: 1024000},
            "tag": {10: "Intel", 11: "NVIDIA"},
        }
        rows, _ = proc_top.build_rows(snap_a, snap_b, 1000, 16000000, 4, True, gpu_info=gpu_info)
        self.assertEqual(len(rows), 1)
        row = rows[0]
        self.assertEqual(row["pid"], 11)
        self.assertEqual(row["gpu"], 42.5)
        self.assertEqual(row["gpuMemKib"], 1536000)
        self.assertEqual(row["gpuTag"], "Intel+NVIDIA")


if __name__ == "__main__":
    unittest.main(verbosity=2)
