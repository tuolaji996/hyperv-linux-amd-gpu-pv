#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# freeze_each.sh <daemon pid> <out dir> : F5 / repeated failures. Whenever the test daemon switches to a new helper
# ("Hardware AVC helper started/recycled ... pid X" in its log), wait until that helper encoded N more frames
# (the helper leaks exactly one eventfd per encoded frame, so N frames = fd count + N), then SIGSTOP it.
# Only children of the given daemon pid are touched.   env: N (default 30)
GP=$1; O=$2; N=${N:-30}; done_pids=" "; SEQ=(${SIGSEQ:-STOP}); k=0   # SIGSEQ="STOP KILL" alternates
while kill -0 $GP 2>/dev/null; do
  for h in $(grep -oE 'Hardware AVC helper (started \(pid|recycled \(pid [0-9]+ ->) [0-9]+' $O/grd.log | grep -oE '[0-9]+$'); do
    [[ $done_pids == *" $h "* ]] && continue
    done_pids="$done_pids$h "
    [ "$(ps -o ppid= -p $h | tr -d ' ')" = "$GP" ] || { echo "$(date +%s.%N) pid $h not a child of $GP, skipped"; continue; }
    base=$(ls /proc/$h/fd | wc -l)
    while [ $(ls /proc/$h/fd 2>/dev/null | wc -l) -lt $((base + N)) ] && kill -0 $h 2>/dev/null; do sleep 0.01; done
    sig=${SEQ[$((k % ${#SEQ[@]}))]}; k=$((k + 1))
    kill -$sig $h && echo "$(date +%s.%N) $sig $h after $N frames (fds $base -> $(ls /proc/$h/fd | wc -l))" | tee -a $O/faults
  done
  sleep 0.1
done
