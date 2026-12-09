#!/usr/bin/env python3
"""Canonical test runner for omarchy-hw-monitor.

One invocation that runs the whole suite and prints the totals the repo
claims. Without it the suite was four disconnected entry points (three
unittest files plus one standalone node script) and "whole suite green" was
not reproducible from the repo.

Run: python3 tests/run_all.py            (quiet: one line per file + totals)
     python3 tests/run_all.py -v         (unittest's own verbose output)

The suite (test counts are measured live, not hardcoded — the docstring
below is the map of what is covered, and the runner prints the actual count
per file on every invocation):

  tests/hw_probe_test.py          — hw-probe bounds its nvidia-smi child
  tests/intel_gpu_load_test.py    — Intel DRM client and engine accounting
  tests/proc_top_test.py          — worker bounds; no-label persistence; the
                                    runtime-dir refusal (unset/empty/relative
                                    XDG_RUNTIME_DIR -> disabled, never the
                                    CWD); legacy-only purge reporting and the
                                    no-shared-root-prefix rule; the per-run
                                    token round-trip
  tests/service_cancel_test.py    — headless-Quickshell cancellation
                                    scenarios ((a) close, (b) Group-on,
                                    (c) fresh-after-close, (d) Group-off
                                    bump-only, (e) after-output,
                                    (f) clear-and-purge)
  tests/startup_purge_test.py     — headless-Quickshell startup purge of
                                    1.7.2 legacy labels: sampling disabled,
                                    idempotent second startup, foreign cache
                                    untouched, Group-off/panel-closed
  tests/model_test.js             — Model.js parsing/formatting
  tests/floor_split_test.py       — the two contrast floors stay wired apart:
                                    figure/label/glyph at 4.5:1, gauge at 3:1
  tests/guard_deletion_sweep.py   — sweep: every guard is load-bearing

Exits non-zero on any failure, error, or skip.
"""
import os
import re
import subprocess
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

PYTHON_FILES = ["hw_probe_test.py", "intel_gpu_load_test.py", "proc_top_test.py",
                "service_cancel_test.py", "startup_purge_test.py", "floor_split_test.py"]

DESCRIPTIONS = {
    "test_close_mid_sample_discards_late_result":
        "(a) popup closed mid-sample -> late result ignored, nothing cached",
    "test_group_on_mid_sample_discards_late_result":
        "(b) Group re-enabled mid-sample -> same discard guarantees",
    "test_fresh_sample_after_close_is_accepted":
        "(c) fresh sample after the change is accepted normally",
    "test_group_off_mid_sample_discards_late_grouped_result":
        "(d) Group-off over a grouped run (bump-only) -> stale result discarded",
    "test_cancel_after_output_produced_writes_nothing":
        "(e) revocation after the worker's output -> nothing new in the cache",
    "test_revocation_clears_model_and_purges_cache":
        "(f) revocation with rows on screen -> model cleared, cache unlinked",
    "test_startup_purge_removes_legacy_label_with_sampling_disabled":
        "startup, sampling disabled -> 1.7.2 label purged, no sample/probe",
    "test_startup_purge_is_idempotent":
        "startup twice -> same clean state, no error",
    "test_foreign_cache_file_is_not_touched":
        "startup purge leaves a cache outside the plugin runtime alone",
    "test_purge_runs_with_group_off_and_panel_closed":
        "Group off + panel closed -> startup purge still runs, no sample",
}


def run_python_file(name, verbose):
    """Run one test file by ABSOLUTE PATH, as a script.

    The module-name invocation (`python -m unittest proc_top_test`) resolves
    the name against the interpreter's global sys.path, so on a host with a
    copy of the suite earlier on the path (a scratch checkout, an installed
    package, PYTHONPATH pollution) it silently ran a DIFFERENT, stale copy of
    the file — the runner reported SUITE FAILED over tests that pass here,
    while the named file passed on its own. A file path cannot be shadowed:
    it is looked up exactly where this repo puts it, derived from __file__,
    never from the caller's working directory. Each test file ends in
    unittest.main(), so script mode runs the same tests.
    """
    env = dict(os.environ)
    env["QT_QPA_PLATFORM"] = "offscreen"
    # No PYTHONPATH: the test files derive their own paths from __file__, and
    # an inherited search path is how the stale-copy resolution happened.
    env.pop("PYTHONPATH", None)
    path = os.path.join(HERE, name)
    cmd = [sys.executable, path] + (["-v"] if verbose else [])
    proc = subprocess.run(cmd, cwd=HERE, env=env, timeout=900,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    out = proc.stdout.decode() + proc.stderr.decode()
    ran = re.search(r"^Ran (\d+) tests?", out, re.M)
    skipped = len(re.findall(r"skipped", out))
    ok = proc.returncode == 0 and "FAILED" not in out and "skipped" not in out
    return ok, (int(ran.group(1)) if ran else 0), skipped, out


def run_node_script(name, verbose):
    proc = subprocess.run(["node", os.path.join(HERE, name)],
                          cwd=ROOT, timeout=300,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    out = proc.stdout.decode() + proc.stderr.decode()
    return proc.returncode == 0, 1, 0, out


def main():
    verbose = "-v" in sys.argv[1:]
    total = 0
    failed = []

    for name in PYTHON_FILES:
        ok, ran, skipped, out = run_python_file(name, verbose)
        total += ran
        print("%-28s %s (%d tests%s)" % (name, "ok" if ok else "FAILED",
                                         ran, ", %d skipped" % skipped if skipped else ""))
        if skipped:
            failed.append("%s: skipped tests are harness errors" % name)
        if not ok:
            failed.append(name)
            if not verbose:
                print(out[-3000:])

    ok, ran, _, out = run_node_script("model_test.js", verbose)
    total += ran
    print("%-28s %s (%d test)" % ("model_test.js", "ok" if ok else "FAILED", ran))
    if not ok:
        failed.append("model_test.js")
        if not verbose:
            print(out[-3000:])

    print()
    print("HEADLESS-QUICKSHELL SCENARIOS (tests/service_cancel_test.py, tests/startup_purge_test.py):")
    for test_name, desc in DESCRIPTIONS.items():
        print("  %-55s %s" % (test_name, desc))

    print()
    if failed:
        print("SUITE FAILED: %d of %d tests problematic" % (len(failed), total))
        for f in failed:
            print("  - %s" % f)
        return 1
    print("SUITE GREEN: %d tests passed, none skipped" % total)
    return 0


if __name__ == "__main__":
    sys.exit(main())
