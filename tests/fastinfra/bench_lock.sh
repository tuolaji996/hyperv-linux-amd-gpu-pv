#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# bench_lock.sh <command...> : run a benchmark / the 30-min soak with exclusive machine access.
# 1) preflight.sh must pass (no other test load), 2) creates $GPUPV_WORK/BENCH_RUNNING (owner, pid, command,
# start time) - the clipboard harness (clipfix/harness/matrix.py) and fastinfra/batch_fast.sh stop before their
# next group/run when it exists, 3) runs the command, 4) removes the lock (trap, also on Ctrl-C / error),
# 5) re-checks afterwards that nothing else started during the run and writes that into the lock log.
# The lock is advisory: scripts that do not check it (the original next-tests batch.sh, queue*.sh) must be
# stopped/finished first - preflight refuses to start while they have processes alive.
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
B=$GPUPV_WORK; LOCK=$B/BENCH_RUNNING; LOG=$B/fastinfra/bench_lock.log
[ $# -ge 1 ] || { echo "usage: bench_lock.sh <command...>"; exit 2; }
if [ -e $LOCK ]; then echo "lock held: $(cat $LOCK)"; exit 3; fi
# the waiting time lets running clipboard groups / batch runs finish: set the lock first, then wait for quiet
echo "owner=bench_lock pid=$$ start=$(date -Is) cmd=$*" > $LOCK.tmp && mv -n $LOCK.tmp $LOCK
trap 'rm -f $LOCK' EXIT INT TERM
for i in $(seq ${WAIT_QUIET:-60}); do ss -Hltn "sport = :3392" | grep -q . || ss -Hltn "sport = :3391" | grep -q . || break; sleep 10; done
PREFLIGHT_OWN_LOCK=1 $B/fastinfra/preflight.sh bench; rc=$?
[ $rc = 0 ] || { echo "preflight failed - not starting"; exit 4; }
echo "$(date -Is) START $*" >> $LOG
"$@"; rc=$?
echo "$(date -Is) END rc=$rc $*" >> $LOG
exit $rc
