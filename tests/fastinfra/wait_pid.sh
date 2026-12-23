#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# wait_pid.sh <pid> [<pid>...] : wait until all given PIDs have exited (no signals, poll 5 s).
# Use this (or flock on a lock file) to chain queues instead of `while pgrep -f <name>; do sleep; done`:
# pgrep -f matches the full command line of ANY process, including the bash -c wrapper that launched or
# wrote the script, so a queue can wait forever on its own launcher (observed 2026-11-29: queue.sh waited on
# "refs.sh" which only matched the launcher shell of queue3.sh; queue2/queue3 waited on queue.sh -> deadlock).
for p in "$@"; do while kill -0 $p 2>/dev/null; do sleep 5; done; done
