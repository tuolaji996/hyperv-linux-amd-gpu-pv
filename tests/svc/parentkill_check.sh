#!/bin/sh
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# daemon SIGKILL case: the process that spawned bwrap (grd-client-test, standing in for grd) dies while
# the helper is SIGSTOPped
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
H=$GPUPV_WORK/helper-next
$H/tests/grd-client-test $H/helper-bwrap.sh hold 2 > ${TMPDIR:-/tmp}/pk.out 2>&1 &
P=$!; sleep 3; B=$(pgrep -P $P); C=$(pgrep -P $B)
echo "client $P bwrap $B helper $C ($(cat /proc/$C/comm))"
kill -STOP $C; kill -KILL $P
for i in 1 2 3 4 5; do sleep 0.05; echo "t=$((i*50))ms bwrap:$(awk '{print $3}' /proc/$B/stat 2>/dev/null || echo gone) helper:$(awk '{print $3}' /proc/$C/stat 2>/dev/null || echo gone)"; done
for p in $B $C; do [ -e /proc/$p ] && { kill -KILL $p; echo "LEFTOVER $p killed"; }; done
rm -f ${TMPDIR:-/tmp}/pk.out
