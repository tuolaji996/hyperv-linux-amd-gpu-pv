#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# GPU-free regression test: vaenc-core.c against an independent decoder model (dpbcheck.py, by the
# round-3 reviewer). usage: run_model.sh N_PICTURES [seeds]
cd "$(dirname "$0")"
n=${1:-200000}; shift; seeds=${*:-1 2 3}
for sc in 0 1 2 3; do for seed in $seeds; do
  refs=$([ $sc = 0 ] && echo 1 || echo 2)
  r=$(./drive $sc $n $seed | python3 dpbcheck.py $refs 2>&1 | tail -1)
  echo "scheme $sc seed $seed n $n: $r"
done; done
