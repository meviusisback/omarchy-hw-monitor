"""Stream the busiest Intel engine's utilization for this user's DRM clients."""

import argparse
from collections import defaultdict
from pathlib import Path
import os
import re
import time


def read_client(path, driver, address):
    with path.open(encoding="utf-8", errors="replace") as stream:
        fields = dict(
            line.rstrip().split(":", 1)
            for line in stream
            if line.startswith("drm-") and ":" in line
        )
    if fields.get("drm-driver", "").strip() != driver or fields.get("drm-pdev", "").strip() != address:
        return None
    client_id = fields.get("drm-client-id", "").strip()
    if not client_id:
        return None

    engines = {}
    prefix = "drm-engine-" if driver == "i915" else "drm-cycles-"
    for key, value in fields.items():
        if not key.startswith(prefix) or key.startswith("drm-engine-capacity-"):
            continue
        engine = key[len(prefix):]
        capacity = int(fields.get(f"drm-engine-capacity-{engine}", "1"))
        busy = int(value.split()[0])
        total = None if driver == "i915" else int(fields[f"drm-total-cycles-{engine}"])
        if capacity > 0:
            engines[engine] = (busy, total, capacity)
    return client_id, engines


def snapshot(driver, address, nodes, proc_root="/proc"):
    clients = {}
    uid = os.getuid()
    with os.scandir(proc_root) as processes:
        for process in processes:
            if not process.name.isdecimal():
                continue
            try:
                if process.stat().st_uid != uid:
                    continue
                directory = Path(process.path)
                with os.scandir(directory / "fd") as descriptors:
                    for fd in descriptors:
                        try:
                            if os.readlink(fd.path) not in nodes:
                                continue
                            client = read_client(directory / "fdinfo" / fd.name, driver, address)
                        except (OSError, KeyError, ValueError, IndexError):
                            continue
                        if client is not None:
                            client_id, engines = client
                            if engines:
                                clients.setdefault(client_id, engines)
            except OSError:
                continue
    return clients


def busiest_engine(previous, current, elapsed):
    loads = defaultdict(float)
    for client_id, engines in current.items():
        prior_engines = previous.get(client_id, {})
        for engine, (busy, total, capacity) in engines.items():
            if engine not in prior_engines:
                continue
            prior_busy, prior_total, _ = prior_engines[engine]
            # DRM counters can briefly go backwards. Retain the high-water mark.
            if busy < prior_busy:
                engines[engine] = (prior_busy, total, capacity)
                busy = prior_busy
            span = elapsed if total is None else total - prior_total
            if span > 0:
                loads[engine] += (busy - prior_busy) / (span * capacity)
    return min(100, 100 * max(loads.values())) if loads else -1


def monitor(card, interval):
    device = Path("/sys/class/drm") / card / "device"
    address = device.resolve(strict=True).name
    driver = (device / "driver").resolve(strict=True).name
    if driver not in ("i915", "xe"):
        return
    nodes = {f"/dev/dri/{node.name}" for node in (device / "drm").iterdir()}
    power_status = device / "power" / "runtime_status"
    previous = {}
    last_sample = 0
    maximum_gap = int(2.5 * interval * 1_000_000_000)
    while True:
        now = time.clock_gettime_ns(time.CLOCK_BOOTTIME)
        elapsed = now - last_sample
        if power_status.read_text().strip() == "suspended":
            current, utilization = {}, 0
        else:
            current = snapshot(driver, address, nodes)
            # Discard gaps spanning suspend, resume, or a stalled process.
            utilization = busiest_engine(previous, current, elapsed) if 0 < elapsed <= maximum_gap else -1
        print(card, f"{utilization:.2f}", flush=True)
        previous, last_sample = current, now
        time.sleep(interval)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("card")
    parser.add_argument("interval", type=int)
    args = parser.parse_args()
    if not re.fullmatch(r"card[0-9]+", args.card) or not 1 <= args.interval <= 60:
        parser.error("expected a DRM card name and an interval from 1 to 60 seconds")
    try:
        monitor(args.card, args.interval)
    except (BrokenPipeError, OSError):
        pass
