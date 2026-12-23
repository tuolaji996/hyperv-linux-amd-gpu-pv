#!/bin/sh
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Observe processes selected by the operator. Account and compositor state are read-only.
exec python3 - "$@" <<'PY'
import argparse
import csv
import os
import sys
import time
from pathlib import Path

parser = argparse.ArgumentParser(description="Sample GNOME Shell and GRD without changing their state")
parser.add_argument("--shell-pid", required=True, type=int)
parser.add_argument("--grd-pid", required=True, type=int)
parser.add_argument("--seconds", type=int, default=300)
parser.add_argument("--out", type=Path, required=True)
args = parser.parse_args()
if min(args.shell_pid, args.grd_pid, args.seconds) < 1 or args.shell_pid == args.grd_pid:
    parser.error("Provide different positive PIDs and a positive duration")

clock_ticks = os.sysconf("SC_CLK_TCK")
page_size = os.sysconf("SC_PAGE_SIZE")


def process_state(pid):
    stat = Path(f"/proc/{pid}/stat").read_text()
    fields = stat.rsplit(") ", 1)[1].split()
    return int(fields[19]), int(fields[11]) + int(fields[12]), int(fields[21]) * page_size


def renderer_env(pid):
    keys = (b"GALLIUM_DRIVER=", b"LIBVA_DRIVER_NAME=")
    fields = Path(f"/proc/{pid}/environ").read_bytes().split(b"\0")
    return dict(item.decode().split("=", 1) for item in fields if item.startswith(keys))


try:
    shell_start, shell_cpu, _ = process_state(args.shell_pid)
    grd_start, grd_cpu, _ = process_state(args.grd_pid)
    renderer = renderer_env(args.shell_pid).get("GALLIUM_DRIVER", "unset")
    if renderer_env(args.grd_pid):
        sys.exit("GRD inherited a renderer override. Correct the test target before measuring.")
    since = time.monotonic()
    with args.out.open("x", newline="") as stream:
        output = csv.writer(stream)
        output.writerow(["seconds", "shell_cpu_cores", "shell_rss_mib",
                         "grd_cpu_cores", "grd_rss_mib", "shell_gallium_driver",
                         "grd_renderer_overrides"])
        previous_time = since
        for sample in range(1, args.seconds + 1):
            time.sleep(max(0, since + sample - time.monotonic()))
            observed = time.monotonic()
            duration = observed - previous_time
            shell_identity, updated_shell_cpu, shell_rss = process_state(args.shell_pid)
            grd_identity, updated_grd_cpu, grd_rss = process_state(args.grd_pid)
            if (shell_identity, grd_identity) != (shell_start, grd_start):
                sys.exit("A measured process was replaced")
            if renderer_env(args.grd_pid):
                sys.exit("GRD gained a renderer override")
            output.writerow([round(observed - since, 3),
                             round((updated_shell_cpu - shell_cpu) / clock_ticks / duration, 4),
                             round(shell_rss / 1048576, 1),
                             round((updated_grd_cpu - grd_cpu) / clock_ticks / duration, 4),
                             round(grd_rss / 1048576, 1), renderer, "absent"])
            stream.flush()
            previous_time = observed
            shell_cpu, grd_cpu = updated_shell_cpu, updated_grd_cpu
except OSError as exc:
    sys.exit(str(exc))
PY
