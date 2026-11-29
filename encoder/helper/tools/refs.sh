#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Reference encodes (vaenc-seq, per-picture sizes) of the stability plan for the deterministic
# comparison with the helper runs, and the upload-race experiment (upload sync off).
cd "$(dirname "$0")"; . ./srcs.sh
R=${RESULTS_DIR:-../results}/stability; PLAN=$R/stab_100k_seed21.plan
run () { # name scheme sync
  timeout 3000 ./ns.sh ./vaenc-seq --plan $PLAN --scheme $2 $SRCS --upload-sync $3 --csv $R/$1.csv > $R/$1.txt 2> $R/$1.err
  echo "$1 rc=$? $(grep -v '^libva\|Dropped' $R/$1.txt)" >> $R/refs_summary.txt
}
run ref_s2_sync1 2 1
run ref_s1_sync1 1 1
run ref_s0_sync1 0 1
run race_s2_sync0_a 2 0
run race_s2_sync0_b 2 0
run race_s2_sync1_b 2 1
