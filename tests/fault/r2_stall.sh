#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# r2_stall.sh <daemon pid> <out dir>: R2. About every INTERVAL s (default 60) SIGSTOP the active (oldest) helper child
# of the test daemon. If no helper runs (backoff), wait until one has been active for 20 s.
GP=$1; O=$2; I=${INTERVAL:-60}
oldest() { for c in $(pgrep -P $GP -x grd-vaenc-next); do [ "$(awk '{print $3}' /proc/$c/stat)" = T ] || echo "$(awk '{print $22}' /proc/$c/stat) $c"; done | sort -n | head -1 | cut -d' ' -f2; }
while kill -0 $GP 2>/dev/null; do
  sleep $I
  h=$(oldest)
  while [ -z "$h" ] && kill -0 $GP 2>/dev/null; do sleep 0.5; h=$(oldest); [ -n "$h" ] && { sleep 20; h=$(oldest); }; done
  [ -n "$h" ] && kill -STOP $h && echo "$(date +%s.%N) STOP $h ($(ls /proc/$h/fd | wc -l) fds)" >> $O/faults
done
