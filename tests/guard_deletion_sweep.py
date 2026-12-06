#!/usr/bin/env python3
"""Guard-deletion sweep for the ungrouped-sample cancellation fix.

For every guard added by the fix, delete it in a scratch copy of the tree and
show the matching regression test (tests/service_cancel_test.py) fails there:

  guard 1  epoch bump + kill on panel close (onProcPanelOpenChanged)
           -> test_close_mid_sample_discards_late_result
  guard 2  epoch bump + kill on Group change (onTopProcGroupChanged)
           -> test_group_on_mid_sample_discards_late_result
  guard 3  stale-result discard in the collector (onStreamFinished epoch check)
           -> both late-result tests (the in-flight run can no longer be
              cancelled before it writes, so the discard is the last resort)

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
TESTS = [
    "tests/service_cancel_test.py",
    "tests/proc_top_test.py",
]

# (name, regex deleted from Service.qml, expected failing test, description)
GUARDS = [
    (
        "guard-1-epoch-bump-on-close",
        r"\n  onProcPanelOpenChanged: \{\n    if \(_destroyed \|\| procPanelOpen\) return\n    _cancelProcTopSample\(\)\n  \}",
        "test_close_mid_sample_discards_late_result",
        "cancel sample when the panel closes",
    ),
    (
        "guard-2-epoch-bump-on-group",
        r"\n    if \(topProcGroup\) \{\n      _cancelProcTopSample\(\)\n    \} else \{\n      procTopEpoch\+\+\n    \}\n    refreshProcTop\(\)",
        "test_group_on_mid_sample_discards_late_result",
        "cancel sample when Group turns back on",
    ),
    (
        "guard-3-stale-discard",
        r"\n        if \(root\._procTopRunningEpoch !== root\.procTopEpoch\) return",
        "test_group_off_mid_sample_discards_late_grouped_result",
        "discard a late result whose epoch no longer matches (the bump-only "
        "path: no kill happens, so the discard is the only defense)",
    ),
]


def run_tests(root, verbose=False):
    """Run the cancel tests; return the set of failing test ids."""
    env = dict(os.environ)
    env["QT_QPA_PLATFORM"] = "offscreen"
    cmd = [sys.executable, "-m", "unittest", "discover", "-s", "tests",
           "-p", "service_cancel_test.py", "-v"]
    proc = subprocess.run(cmd, cwd=root, env=env, timeout=600,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    out = proc.stdout.decode() + proc.stderr.decode()
    failed = set()
    for line in out.splitlines():
        # unittest -v prints "test_x (__main__.Class.test_x) ... FAIL" or
        # "test_x ... ok" / "... skipped"
        m = re.match(r"(test_\w+) \(__main__\.(\w+)\.(\w+)\)", line)
        if m and ("FAIL" in line or "ERROR" in line):
            failed.add(m.group(1))
    return failed, out


def run_single_test(root, test_name):
    env = dict(os.environ)
    env["QT_QPA_PLATFORM"] = "offscreen"
    proc = subprocess.run(
        [sys.executable, "-m", "unittest",
         "service_cancel_test.TestLateSampleDiscarded." + test_name],
        cwd=os.path.join(root, "tests"), env=env, timeout=120,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return proc.returncode != 0


def make_scratch():
    scratch = tempfile.mkdtemp(prefix="guardsweep-")
    dst = os.path.join(scratch, "plugin")
    shutil.copytree(ROOT, dst, ignore=shutil.ignore_patterns(
        ".git", "__pycache__", "*.qmlc", "build"))
    return dst


def main():
    # Baseline: all tests pass with the guards in place.
    print("== baseline (guards present) ==")
    ok = all(run_single_test(ROOT, t) is False for t in
             ["test_close_mid_sample_discards_late_result",
              "test_group_on_mid_sample_discards_late_result",
              "test_group_off_mid_sample_discards_late_grouped_result",
              "test_fresh_sample_after_close_is_accepted"])
    if not ok:
        print("FAIL: baseline tests do not pass on the guarded tree")
        return 1
    print("PASS: all four scenarios pass on the guarded tree\n")

    failures = []
    for name, pattern, expected, desc in GUARDS:
        print("== %s: delete the guard (%s) ==" % (name, desc))
        scratch = make_scratch()
        try:
            service = os.path.join(scratch, "Service.qml")
            with open(service, "r") as fh:
                src = fh.read()
            mutated, n = re.subn(pattern, "", src)
            if n == 0:
                print("SKIP: pattern not found in Service.qml (fix drifted?)")
                failures.append((name, "pattern not found"))
                continue
            with open(service, "w") as fh:
                fh.write(mutated)
            results = {}
            for test_name in ["test_close_mid_sample_discards_late_result",
                              "test_group_on_mid_sample_discards_late_result",
                              "test_group_off_mid_sample_discards_late_grouped_result",
                              "test_fresh_sample_after_close_is_accepted"]:
                results[test_name] = run_single_test(scratch, test_name)
            failing = [t for t, f in results.items() if f]
            expected_names = [s.strip() for s in expected.split(" AND ")]
            hit = all(t in failing for t in expected_names)
            print("  failing: %s" % (", ".join(failing) if failing else "none"))
            if hit:
                print("  OK: %s -> %s\n" % (name, expected))
            else:
                print("  FAIL: %s did not fail the expected test(s): %s\n"
                      % (name, expected))
                failures.append((name, expected))
        finally:
            shutil.rmtree(scratch, ignore_errors=True)

    if failures:
        print("GUARDS NOT PROVEN: " + ", ".join(n for n, _ in failures))
        return 1
    print("All guards proven load-bearing:")
    for name, _, expected, _ in GUARDS:
        print("  %s -> %s" % (name, expected))
    return 0


if __name__ == "__main__":
    sys.exit(main())
