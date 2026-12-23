#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# waitexit.sh <pid> <timeout s> <label>: sends nothing; waits until <pid> is gone or a zombie, prints elapsed time
p=$1; to=$2; t0=$(date +%s%N)
while :; do
  st=$(sed 's/.*) //' /proc/$p/stat 2>/dev/null | cut -d' ' -f1)
  [ -z "$st" ] || [ "$st" = Z ] && break
  [ $(( ($(date +%s%N) - t0) / 1000000 )) -ge $((to * 1000)) ] && { echo "$3: NOT exited after $to s (state $st)"; exit 1; }
  sleep 0.02
done
echo "$3: exited after $(( ($(date +%s%N) - t0) / 1000000 )) ms"
