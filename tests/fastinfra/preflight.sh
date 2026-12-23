#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# preflight.sh : passive check (no signals) of everything that would disturb a benchmark or a rig run.
#   preflight.sh                  exit 0 only if NO other test load is alive (for benchmarks / soak)
#   preflight.sh --rig-ok-if-none exit 0 if no GPU standalone encode, no other rig on 3391/340x, no BENCH_RUNNING
# Matches processes by exact executable name (pgrep -x) or by listening port - never by pgrep -f on a pattern
# (pgrep -f also matches the command line of the shell that launched a script; that deadlocked queue.sh, see REPORT).
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
B=$GPUPV_WORK; MODE=${1:-bench}; bad=0
say() { echo "preflight: $*"; bad=1; }
[ -e $B/BENCH_RUNNING ] && [ -z "$PREFLIGHT_OWN_LOCK" ] && say "BENCH_RUNNING exists: $(cat $B/BENCH_RUNNING 2>/dev/null | head -1)"
for x in grd-vaenc-next vaenc-seq vaenc-check sdl-freerdp xfreerdp ffmpeg; do
  n=$(pgrep -cx $x); [ "$n" -gt 0 ] && say "$n x $x running"; done
n=$(pgrep -fc '^python3 [^ ]*helper_test\.py'); [ "$n" -gt 0 ] && say "$n x helper_test.py running"
# clipboard rig (port 3392, wayland-clipsrv, llvmpipe, no GPU encode, ~0.1 core) may run beside CORRECTNESS rigs
n=$(pgrep -fa '^gnome-shell --headless' | grep -vc 'wayland-clipsrv'); [ "$n" -gt 0 ] && say "$n private headless gnome-shell instance(s) of a GPU rig running"
for p in 3391 3401 3402; do ss -Hltn "sport = :$p" | grep -q . && say "port $p is listening (GPU test rig instance)"; done
if ss -Hltn "sport = :3392" | grep -q . || pgrep -fa '^gnome-shell --headless' | grep -q wayland-clipsrv; then
  [ "$MODE" = bench ] && say "clipboard rig (3392) is running" || echo "preflight: note: clipboard rig (3392) running - OK for correctness runs"; fi
if [ "$MODE" = bench ]; then
  read l1 l5 _ < /proc/loadavg
  python3 -c "import sys; sys.exit(0 if $l1 < 1.5 else 1)" || say "load average $l1 (>1.5): something else is busy"
  some=$(awk -F'avg10=' '/^some/{split($2,a," "); print a[1]}' /proc/pressure/cpu)
  python3 -c "import sys; sys.exit(0 if $some < 5 else 1)" || say "CPU PSI some avg10=$some% (>5%)"
fi
[ $bad = 0 ] && echo "preflight: OK ($MODE)"
exit $bad
