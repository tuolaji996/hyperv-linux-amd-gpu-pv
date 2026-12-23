#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# par_batch.sh <N 1|2> <specfile> : CORRECTNESS runs only. Splits the spec lines round-robin over N rig instances
# (INST=1..N, ports 3401/3402, own Wayland names and copies of the test grd data dir) and runs them side by side.
# Afterwards flags every run whose verdict could be a contention artefact (helper timeout, x264 fallback, missing
# shot, client gap > 400 ms) as RERUN_SERIAL in par_batch.flags - re-run those with batch_fast.sh (INST=1, alone).
# NEVER use for: benchmarks (fps/CPU/latency/bitrate), R1 bandwidth decision runs, gap/latency assertions, the soak.
# Do not run while a GPU standalone encode (vaenc-seq / helper_test.py) or another rig batch is running.
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
B=$GPUPV_WORK; D=$B/fastinfra; N=${1:-2}; SPEC=$2
[ "$N" -ge 1 ] && [ "$N" -le 2 ] || { echo "N must be 1 or 2 (8 vCPU: one rig uses ~3.5 vCPU)"; exit 2; }
$D/preflight.sh --rig-ok-if-none || exit 3
OUTROOT=${OUTROOT:-$B/results/next/fault/runs}; export OUTROOT
for i in $(seq $N); do grep -vE '^\s*(#|$)' "$SPEC" | awk -v n=$N -v i=$i '(NR-1)%n==i-1' > $D/par_spec_$i.txt; done
for i in $(seq $N); do INST=$i $D/batch_fast.sh $D/par_spec_$i.txt > $D/par_batch_$i.log 2>&1 & sleep 3; done
wait
: > $D/par_batch.flags
for L in $(cat $D/par_spec_*.txt | awk '{print $1}'); do
  S=$OUTROOT/$L/summary.txt; G=$OUTROOT/$L/grd.log
  why=""
  [ -s "$S" ] || why="$why no_summary"
  grep -q 'shot [0-9] missing' $OUTROOT/$L/psnr.txt 2>/dev/null && why="$why shot_missing"
  grep -qE '[1-9][0-9]* timeouts' "$S" 2>/dev/null && why="$why helper_timeout"
  grep -q 'TIMEOUT' $OUTROOT/$L/readiness 2>/dev/null && why="$why readiness_timeout"
  g=$(grep -oE 'max gap during motion: [0-9]+' "$S" 2>/dev/null | grep -oE '[0-9]+$'); [ -n "$g" ] && [ "$g" -gt 400 ] && why="$why motion_gap_${g}ms"
  [ -n "$why" ] && echo "RERUN_SERIAL $L:$why" >> $D/par_batch.flags
done
echo "par_batch done: $(cat $D/par_spec_*.txt | wc -l) runs on $N instances; $(wc -l < $D/par_batch.flags) flagged (see par_batch.flags)"
