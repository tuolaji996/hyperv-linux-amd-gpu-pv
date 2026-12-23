#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""Check isolated RDP runs against the published reference thresholds."""
import argparse
import datetime
import json
import re
import sys
from pathlib import Path

DEFAULT_THRESHOLDS = Path(__file__).resolve().parents[1] / "thresholds.json"
CHANNELS = r"Y=\s*(\S+)\s+Cb=\s*(\S+)\s+Cr=\s*(\S+)"
STATS = re.compile(
    r"(\d+) hardware pictures .*?, (\d+) x264 pictures, \d+ helper starts, "
    r"(\d+) recycles, (\d+) init failures, (\d+) timeouts, (\d+) other failures"
)
CODEC = {"sw": "AVC444v2", "hw444": "AVC444v2", "hw420": "AVC420", "rfx": "CAPROGRESSIVE"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read(run, name):
    return (run / name).read_text(errors="replace")


def check_client(run, mode):
    require("client alive at end: yes" in read(run, "client_alive"), "client exited before the end")
    require("STILL ALIVE" not in read(run, "leftover"), "daemon left child processes running")
    require("final SIGTERM: exited" in read(run, "shutdown"), "daemon did not shut down cleanly")
    client = read(run, "client.log")
    require(f"codecId: RDPGFX_CODECID_{CODEC[mode]}" in client, f"client never received {CODEC[mode]}")
    require("RecvEndFramePdu" in client, "no client frame trace")


def check_psnr(report, limits, shot):
    settled = report.rsplit(shot, 1)
    require(len(settled) == 2, f"missing PSNR for {shot}")
    require("alignment: best offset (0, 0)" in settled[-1], "source and decoded pictures are misaligned")
    observed = {
        label.strip(): tuple(map(float, values))
        for label, *values in re.findall(rf"^(.+?)\s+PSNR\s+{CHANNELS}", settled[-1], re.MULTILINE)
    }
    for label, floors in limits.items():
        values = observed.get(label, ())
        require(len(values) == 3 and all(value >= floor for value, floor in zip(values, floors)),
                f"{label}: measured {values}, required {floors} dB (Y/Cb/Cr)")


def check_recovery(run, log, case, limit):
    signal = case.removeprefix("fault-").upper()
    faults = re.findall(rf"^(\S+) {signal} [1-9]\d* fault@", read(run, "faults"), re.MULTILINE)
    require(len(faults) == 1, f"expected one delivered SIG{signal}")
    fault = datetime.datetime.fromtimestamp(float(faults[0]))
    times = re.findall(r"(\d\d:\d\d:\d\d\.\d+): \[RDP\] Hardware AVC helper started \(", log)
    elapsed = []
    for stamp in times:
        time = datetime.time.fromisoformat(stamp)
        for day in (fault.date(), fault.date() + datetime.timedelta(days=1)):
            seconds = (datetime.datetime.combine(day, time) - fault).total_seconds()
            if 0 <= seconds <= limit:
                elapsed.append(seconds)
    require(elapsed, f"hardware did not recover within {limit} s of SIG{signal}")
    print(f"Hardware resumed {min(elapsed):.3f} s after SIG{signal}")


def check_recycling(log, limit):
    recycles = re.findall(r"Hardware AVC helper recycled .*? after (\d+) (?:pictures|frames), (\d+) open fds", log)
    require(len(recycles) >= 2, "need two completed recyclings to inspect a replacement helper")
    rate = max(1000 * int(fds) / int(pictures) for pictures, fds in recycles[1:])
    require(0 < rate <= limit, f"replacement helper used {rate:.1f} fds per 1000 pictures, limit {limit}")
    print(f"{len(recycles)} recycles, replacement helper maximum {rate:.1f} fds per 1000 pictures")


def check_soak(run, limits, cycles):
    samples = [json.loads(line) for line in read(run, "samples.ndjson").splitlines()]
    span = samples[-1]["t"] - samples[0]["t"] if len(samples) >= 2 else 0
    require(span >= cycles * 300, f"sample span {span:.1f} s below the {cycles * 300} s workload")
    for role, field, key in (
        ("daemon", "fds", "max_daemon_fds"),
        ("daemon", "rss", "max_daemon_rss_mib"),
        ("helper", "fds", "max_helper_fds"),
        ("helper", "rss", "max_helper_rss_mib"),
    ):
        values = [process[field] for sample in samples for name, process in sample["procs"].items()
                  if name.startswith(role + ":") and process[field] > 0]
        require(values, f"no {role} {field} samples")
        peak = max(values)
        require(peak <= limits[key], f"{role} {field} peak {peak} exceeds {limits[key]}")
        print(f"Peak {role} {field}: {peak}")


def check(run, mode, case, cycles, thresholds):
    if case == "throughput":
        metrics = json.loads(read(run, "metrics.json"))
        require(metrics["valid"] and metrics["frames"] > 0, "invalid throughput sample")
        if mode != "rfx":
            require(metrics["codecs_in_window"].get(CODEC[mode], 0) > 0,
                    f"throughput sample never received {CODEC[mode]}")
        require("STILL ALIVE" not in read(run, "leftover"), "daemon left child processes running")
        return
    check_client(run, mode)
    log = read(run, "grd.log")
    if mode == "sw":
        require(re.search(r"AVC x264: [1-9]\d* pictures", log) and "AVC hardware:" not in log,
                "expected software-only AVC encoding")
    elif mode != "rfx":
        records = STATS.findall(log)
        require(len(records) == 1, "expected one complete AVC encode session")
        hardware, software, _, init, timeout, other = map(int, records[0])
        require(hardware > 0, "no hardware pictures")
        expected = {"fault-kill": (0, 0, 1), "fault-stop": (0, 1, 0)}.get(case, (0, 0, 0))
        require((init, timeout, other) == expected, f"unexpected helper failures: {init}/{timeout}/{other}")
        if case.startswith("fault-"):
            require(software > 5, "no x264 fallback after the helper failed")
            check_recovery(run, log, case, thresholds["recovery"]["max_seconds"])
    if case == "recycle":
        check_recycling(log, thresholds["recycle"]["maximum_fds_per_1000_pictures"])
    if case == "soak":
        check_soak(run, thresholds["soak"], cycles)
        return
    floors = thresholds["settled_psnr_db"][mode]
    if case in {"fault-kill", "fault-stop"}:
        floors = {**floors, "gradients": thresholds["recovery_psnr_db"]["gradients"]}
    check_psnr(read(run, "psnr.txt"), floors, "-- 4s after motion stopped")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path)
    parser.add_argument("mode", choices=CODEC)
    parser.add_argument("case")
    parser.add_argument("cycles", type=int, nargs="?", default=2)
    args = parser.parse_args()
    try:
        thresholds = json.loads(DEFAULT_THRESHOLDS.read_text())
        check(args.run, args.mode, args.case, args.cycles, thresholds)
    except (OSError, ValueError) as exc:
        print(f"{args.run.name}: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
