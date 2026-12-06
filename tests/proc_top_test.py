#!/usr/bin/env python3
"""Bounds for proc_top.py: merge candidates and scan-host cardinality.

Run: python3 tests/proc_top_test.py
"""
import json
import os
import subprocess
import sys
import time
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import proc_top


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


if __name__ == "__main__":
    unittest.main()


class TestWorkerPersistsNoLabels(unittest.TestCase):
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
        path = proc_top._browser_cache_path()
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
        path = proc_top._browser_cache_path()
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
        path = proc_top._browser_cache_path()
        proc_top.purge_browser_cache()
        with open(path, "w") as fh:
            json.dump({"_v": proc_top.CACHE_VERSION}, fh)
        orphan = path.replace(".json", ".json")  # cache path
        base = os.path.dirname(path)
        tmp = os.path.join(base, ".hw_monitor_cache.deadbeef.tmp")
        with open(tmp, "w") as fh:
            fh.write("{}")
        self.addCleanup(proc_top.purge_browser_cache)
        proc_top.purge_browser_cache()
        self.assertFalse(os.path.exists(path), "cache not unlinked")
        self.assertFalse(os.path.exists(tmp), "tmp orphan not swept")
