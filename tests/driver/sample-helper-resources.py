#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""Sample only the VA encoder helper descended from a standalone test program."""

import argparse
import json
import subprocess
import time
from pathlib import Path


def descendants(pid):
    try:
        contents = Path(f"/proc/{pid}/task/{pid}/children").read_text()
    except OSError:
        return
    for child in map(int, contents.split()):
        yield child
        yield from descendants(child)


def sample(pid):
    proc = Path(f"/proc/{pid}")
    try:
        if proc.joinpath("comm").read_text().strip() != "grd-vaenc-next":
            return None
        mappings = proc.joinpath("maps").read_text().splitlines()
        driver = next(
            (line.rsplit(maxsplit=1)[-1] for line in mappings
             if "drv_video.so" in line or "libgallium" in line),
            None,
        )
        status = proc.joinpath("status").read_text().splitlines()
        rss = int(next(line.split()[1] for line in status if line.startswith("VmRSS:")))
        fds = len(list(proc.joinpath("fd").iterdir()))
    except (OSError, StopIteration):
        return None
    if driver is None:
        return None
    return driver, fds, rss


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if not args.command:
        parser.error("supply the standalone helper test command")

    start = time.monotonic()
    rows = []
    drivers = set()
    child = subprocess.Popen(args.command)
    try:
        while child.poll() is None:
            for pid in descendants(child.pid):
                result = sample(pid)
                if result is not None:
                    driver, fds, rss = result
                    drivers.add(driver)
                    rows.append({
                        "elapsed_s": round(time.monotonic() - start, 2),
                        "fds": fds,
                        "rss_kib": rss,
                    })
            time.sleep(0.5)
    finally:
        if child.poll() is None:
            child.terminate()
            child.wait()
    with args.output.open("x") as output:
        json.dump({"samples": rows, "mapped_driver_paths": sorted(drivers)}, output, indent=2)
        output.write("\n")
    if child.returncode == 0 and not rows:
        parser.exit(1, "No encoder helper with a mapped Mesa driver was sampled\n")
    return child.returncode


if __name__ == "__main__":
    raise SystemExit(main())
