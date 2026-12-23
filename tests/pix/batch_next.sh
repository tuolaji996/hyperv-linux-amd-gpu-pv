#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Round-2 rig runs (T4): build/grd-next + helper-next per reference scheme. Summary per run in out/<label>.summary
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
cd $TESTS_DIR/pix
B=$GPUPV_WORK; NEW=$B/build/grd-next/src/gnome-remote-desktop-daemon; H=$B/helper-next/helper-ns.sh
run() { local L=$1; shift; env "$@" ./pixtest.sh $L > out/$L.summary 2>&1; rm -f /run/user/$UID/gnome-shell-disable-extensions /run/user/$UID/wayland-pix*; echo "done $L"; }
mkdir -p out
for spec in "$@"; do
  case $spec in
    s[0-3])        run N_hw444_$spec GRD_BIN=$NEW HELPER=$H GRD_ENV=GRD_AVC_HW_REF_SCHEME=${spec#s} ;;
    s[0-3]_1440)   run N_hw444_$spec GRD_BIN=$NEW HELPER=$H GRD_ENV=GRD_AVC_HW_REF_SCHEME=${spec:1:1} RES=2560x1440 ;;
    fault_s[0-3])  run N_fault_${spec#fault_} GRD_BIN=$NEW HELPER=$H GRD_ENV="GRD_AVC_HW_REF_SCHEME=${spec#fault_s} GRD_AVC_HW_DUAL_FRAMES=1" FAULT_AT=3 ;;
    recycle_s[0-3]) run N_recycle_${spec#recycle_} GRD_BIN=$NEW HELPER=$H GRD_ENV="GRD_AVC_HW_REF_SCHEME=${spec#recycle_s} GRD_AVC_HW_RECYCLE_FRAMES=150" ;;
    hw420)         run N_hw420 GRD_BIN=$NEW HELPER=$H GRD_ENV=GRD_AVC_HW_AVC420=1 ;;
    sw444)         run N_sw444 GRD_BIN=$NEW ;;
  esac
done
