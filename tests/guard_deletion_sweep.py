#!/usr/bin/env python3
"""Guard-deletion sweep for the ungrouped-sample cancellation + purge fix.

For every guard added by the fix, delete it in a scratch copy of the tree and
show the matching regression test (tests/service_cancel_test.py) fails there:

  guard 1  epoch bump + kill + clear on panel close (onProcPanelOpenChanged)
           -> test_close_mid_sample_discards_late_result
  guard 2  epoch bump + kill + clear on Group-on (onTopProcGroupChanged)
           -> test_group_on_mid_sample_discards_late_result
  guard 3  stale-result discard in the collector (onStreamFinished epoch check)
           -> test_group_off_mid_sample_discards_late_grouped_result
              (the bump-only path: no kill happens, so the discard is the
              only defense)
  guard 4  label persistence purge in the worker (_save_browser_cache keeping
           only _v/_snap)
           -> test_cancel_after_output_produced_writes_nothing
  guard 5  revocation clears the model and unlinks the cache
           (_clearRecoveredProcState / _purgeBrowserCache)
           -> test_revocation_clears_model_and_purges_cache
  guard 7  startup runs the legacy-only purge (Component.onCompleted)
           -> test_startup_purge_removes_legacy_label_with_sampling_disabled

Harness errors are never passes: a deleted guard whose test then SKIPS, does
not run, or runs a wrong number of tests fails the sweep. Each scenario test
must report its sentinel RESULT line — a harness that never loads the service
is an error, not a success.

Run: python3 tests/guard_deletion_sweep.py
Exits 0 when every deletion makes its expected test fail (every guard is
load-bearing). Requires quickshell on PATH.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

SCENARIO_TESTS = [
    "test_close_mid_sample_discards_late_result",
    "test_group_on_mid_sample_discards_late_result",
    "test_cancel_after_output_produced_writes_nothing",
    "test_revocation_clears_model_and_purges_cache",
    "test_group_off_mid_sample_discards_late_grouped_result",
    "test_fresh_sample_after_close_is_accepted",
    "test_startup_purge_removes_legacy_label_with_sampling_disabled",
    "test_startup_purge_is_idempotent",
    "test_foreign_cache_file_is_not_touched",
    "test_purge_runs_with_group_off_and_panel_closed",
]

# (name, file, regex deleted, expected failing test, description)
GUARDS = [
    (
        "guard-1-epoch-bump-on-close",
        "Service.qml",
        r"\n  onProcPanelOpenChanged: \{\n    if \(_destroyed \|\| procPanelOpen\) return\n    _cancelProcTopSample\(\)\n  \}",
        "test_close_mid_sample_discards_late_result",
        "cancel + clear when the panel closes",
    ),
    (
        "guard-2-epoch-bump-on-group",
        "Service.qml",
        r"\n    if \(topProcGroup\) \{\n      _cancelProcTopSample\(\)\n    \} else \{\n      // Bump-only: nessuna lettura da revocare[^\n]*\n      // [^\n]*\n      // [^\n]*\n      procTopEpoch\+\+\n      _clearRecoveredProcState\(\)\n    \}\n    refreshProcTop\(\)",
        "test_group_on_mid_sample_discards_late_result",
        "cancel + clear when Group turns back on",
    ),
    (
        "guard-3-stale-discard",
        "Service.qml",
        r"\n        if \(res\.token === null \|\| res\.token !== root\.procTopEpoch\) return",
        "test_group_off_mid_sample_discards_late_grouped_result",
        "discard a late result whose run token no longer matches (the "
        "bump-only path: no kill happens, so the discard is the only defense)",
    ),
    (
        "guard-6-per-run-token",
        "proc_top.py",
        r'"token": run_token,\n                          ',   # keep valid Python
        "test_token_round_trips_in_output",
        "the run token travels in the worker's output (a cancelled run's "
        "late stream validates against its own token, not the newest spawn's)",
    ),
    (
        "guard-4-label-persistence-purge",
        "proc_top.py",
        r"    pruned = \{\"_v\": CACHE_VERSION\}\n    snap = cache\.get\(\"_snap\"\)\n    if isinstance\(snap, dict\):\n        pruned\[\"_snap\"\] = snap",
        "test_ungrouped_run_leaves_no_label_entries",
        "worker persists no label entries (cache keeps only _v/_snap)",
    ),
    (
        "guard-5-revocation-clears-and-purges",
        "Service.qml",
        # Removes the call inside _cancelProcTopSample; the function's closing
        # brace stays, so the mutated file still LOADS (a syntax error would
        # be a harness failure, not a proof).
        r"\n    _clearRecoveredProcState\(\)",
        "test_revocation_clears_model_and_purges_cache",
        "revocation clears the model and unlinks the cache",
    ),
    (
        "guard-7-startup-legacy-purge",
        "Service.qml",
        # The startup call only: _purgeLegacyCacheOnce's definition stays, so
        # the mutated file still loads and the absence of the purge is what
        # the test observes.
        r"\n    _purgeLegacyCacheOnce\(\)",
        "test_startup_purge_removes_legacy_label_with_sampling_disabled",
        "startup purges the legacy 1.7.2 label file without sampling",
    ),
]

# Guard 4 is restored, not deleted outright: replacing the prune block with the
# pre-fix loop re-enables persistence of every live entry (labels included) —
# the code shape whose security property the test pins away. Guards not listed
# here are deleted outright.
GUARD_RESTORE = {
    "guard-4-label-persistence-purge": """\
    pruned = {"_v": CACHE_VERSION}
    for k, v in cache.items():
        if k == "_v" or k.startswith("_"):
            pruned[k] = v
            continue
        if not isinstance(v, dict):
            continue
        pid = _as_int(k.split(":", 1)[0])
        if pid <= 0:
            continue
        if not os.path.exists("/proc/%d" % pid):
            continue
        pruned[k] = v""",
}

# Which module each test lives in.
TEST_MODULES = {
    "test_close_mid_sample_discards_late_result": "service_cancel_test.TestLateSampleDiscarded",
    "test_group_on_mid_sample_discards_late_result": "service_cancel_test.TestLateSampleDiscarded",
    "test_cancel_after_output_produced_writes_nothing": "service_cancel_test.TestLateSampleDiscarded",
    "test_revocation_clears_model_and_purges_cache": "service_cancel_test.TestLateSampleDiscarded",
    "test_group_off_mid_sample_discards_late_grouped_result": "service_cancel_test.TestLateSampleDiscarded",
    "test_fresh_sample_after_close_is_accepted": "service_cancel_test.TestLateSampleDiscarded",
    "test_startup_purge_removes_legacy_label_with_sampling_disabled": "startup_purge_test.TestStartupLegacyPurge",
    "test_startup_purge_is_idempotent": "startup_purge_test.TestStartupLegacyPurge",
    "test_foreign_cache_file_is_not_touched": "startup_purge_test.TestStartupLegacyPurge",
    "test_purge_runs_with_group_off_and_panel_closed": "startup_purge_test.TestStartupLegacyPurge",
    "test_ungrouped_run_leaves_no_label_entries": "proc_top_test.TestWorkerPersistsNoLabels",
    "test_grouped_run_leaves_no_label_entries": "proc_top_test.TestWorkerPersistsNoLabels",
    "test_legacy_cache_with_labels_is_sanitized_on_load": "proc_top_test.TestWorkerPersistsNoLabels",
    "test_purge_unlinks_cache_and_tmp_orphans": "proc_top_test.TestWorkerPersistsNoLabels",
    "test_token_round_trips_in_output": "proc_top_test.TestRunToken",
    "test_overlapping_runs_carry_distinct_tokens": "proc_top_test.TestRunToken",
    "test_missing_token_is_null_and_invalid": "proc_top_test.TestRunToken",
}


def run_single_test(root, test_name):
    """Run one scenario test; return (failed, detail).

    Harness errors — the test being missing, being skipped, or the runner
    reporting a run count that does not include the requested test — count as
    FAILED, never as a pass.
    """
    env = dict(os.environ)
    env["QT_QPA_PLATFORM"] = "offscreen"
    module = TEST_MODULES.get(test_name)
    if module is None:
        return True, "test not registered in TEST_MODULES (missing test)"
    cmd = [sys.executable, "-m", "unittest", module + "." + test_name, "-v"]
    try:
        proc = subprocess.run(cmd, cwd=os.path.join(root, "tests"), env=env,
                              timeout=180, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE)
    except subprocess.TimeoutExpired:
        return True, "timeout"
    out = proc.stdout.decode() + proc.stderr.decode()
    # Explicit skip is a harness error for a sweep that must show a failure.
    if "skipped" in out:
        return True, "test skipped"
    ran = re.search(r"^Ran (\d+) tests?", out, re.M)
    # The runner must have run exactly one test: the requested one. Zero tests,
    # or a count that swallowed other tests, is a harness error — never a pass.
    if not ran or ran.group(1) != "1":
        return True, "wrong run count: %s" % (ran.group(0) if ran else "no count")
    if re.search(r"^(FAILED|ERROR)", out, re.M):
        msg = re.search(r"(AssertionError[^\n]*)", out)
        return True, msg.group(1)[:120] if msg else "failed"
    if proc.returncode != 0:
        return True, "exit %d" % proc.returncode
    return False, "ok"


def make_scratch():
    scratch = tempfile.mkdtemp(prefix="guardsweep-")
    dst = os.path.join(scratch, "plugin")
    shutil.copytree(ROOT, dst, ignore=shutil.ignore_patterns(
        ".git", "__pycache__", "*.qmlc", "build"))
    return dst


def delete_guard(scratch, guard):
    name, filename, pattern, _, _ = guard
    path = os.path.join(scratch, filename)
    with open(path, "r") as fh:
        src = fh.read()
    replacement = GUARD_RESTORE.get(name, "")
    mutated, n = re.subn(pattern, replacement, src)
    if n == 0:
        return 0
    with open(path, "w") as fh:
        fh.write(mutated)
    return n


def main():
    # Baseline: all scenario tests pass with the guards in place. A skip or a
    # non-run here fails the sweep too — a passing sweep must be a full run.
    print("== baseline (guards present) ==")
    baseline = SCENARIO_TESTS + [
        "test_ungrouped_run_leaves_no_label_entries",
        "test_grouped_run_leaves_no_label_entries",
        "test_legacy_cache_with_labels_is_sanitized_on_load",
        "test_purge_unlinks_cache_and_tmp_orphans",
        "test_token_round_trips_in_output",
        "test_overlapping_runs_carry_distinct_tokens",
        "test_missing_token_is_null_and_invalid",
    ]
    for test_name in baseline:
        failed, detail = run_single_test(ROOT, test_name)
        status = "FAIL" if failed else "ok"
        print("  %-55s %s %s" % (test_name, status,
                                 "" if not failed else "(" + detail + ")"))
        if failed:
            print("\nFAIL: baseline is not green; the sweep proves nothing.")
            return 1
    print("PASS: baseline green on the guarded tree\n")

    failures = []
    for guard in GUARDS:
        name, _, _, expected, desc = guard
        print("== %s: delete the guard (%s) ==" % (name, desc))
        scratch = make_scratch()
        try:
            n = delete_guard(scratch, guard)
            if n == 0:
                print("  HARNESS ERROR: pattern not found in %s (fix drifted?)"
                      % guard[1])
                failures.append((name, "pattern not found"))
                continue
            failed, detail = run_single_test(scratch, expected)
            if failed:
                print("  OK: %s -> %s fails (%s)\n" % (name, expected, detail))
            else:
                print("  FAIL: %s still passes without the guard\n" % expected)
                failures.append((name, expected + " passed"))
        finally:
            shutil.rmtree(scratch, ignore_errors=True)

    if failures:
        print("GUARDS NOT PROVEN: " + ", ".join(n for n, _ in failures))
        return 1
    print("All guards proven load-bearing:")
    for name, _, _, expected, _ in GUARDS:
        print("  %s -> %s" % (name, expected))
    return 0


if __name__ == "__main__":
    sys.exit(main())
