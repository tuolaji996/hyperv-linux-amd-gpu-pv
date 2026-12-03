#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# GPU-free regression test: vaenc-core.c against an independent decoder model (dpbcheck.py, by the
# round-3 reviewer). usage: run_model.sh N_PICTURES [seeds]
set -euo pipefail
cd "$(dirname "$0")"
n=${1:-200000}
if (( $# )); then shift; fi
if (( $# == 0 )); then set -- 1 2 3; fi
for scheme in 0 1 2 3; do
  refs=2
  if [[ $scheme == 0 ]]; then refs=1; fi
  for seed; do
    printf 'scheme %s seed %s pictures %s\n' "$scheme" "$seed" "$n"
    "${MODEL_DRIVER:-./drive}" "$scheme" "$n" "$seed" | python3 dpbcheck.py "$refs" "$n"
  done
done
