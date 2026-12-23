#!/bin/sh
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# bwrap --die-with-parent: does SIGKILL of bwrap kill a SIGSTOPped child?
bwrap --dev-bind / / --die-with-parent -- sleep 100 &
B=$!; sleep 0.3; C=$(pgrep -P $B); echo "bwrap $B child $C state $(awk '{print $3}' /proc/$C/stat)"
kill -STOP $C; sleep 0.1; echo "child stopped: $(awk '{print $3}' /proc/$C/stat)"
kill -KILL $B; wait $B 2>/dev/null
for i in 1 2 3 4 5 6 7 8 9 10; do s=$(awk '{print $3, $4}' /proc/$C/stat 2>/dev/null); echo "t=${i}00ms child state/ppid: ${s:-gone}"; [ -z "$s" ] && break; sleep 0.1; done
[ -e /proc/$C ] && { grep -E "SigPnd|ShdPnd|State" /proc/$C/status; kill -KILL $C; echo "killed leftover $C"; }
