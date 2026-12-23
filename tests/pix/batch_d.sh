#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Runs the pixel-correctness configurations of task D/E sequentially; summary per run in out/<label>.summary
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
cd $TESTS_DIR/pix
B=$GPUPV_WORK; NEW=$B/build/grd-next/src/gnome-remote-desktop-daemon; STOCK=/usr/libexec/gnome-remote-desktop-daemon; H=$B/helper-next/helper-ns.sh
run() { local L=$1; shift; env "$@" ./pixtest.sh $L > out/$L.summary 2>&1; rm -f /run/user/$UID/gnome-shell-disable-extensions /run/user/$UID/wayland-gputest* /run/user/$UID/wayland-pix*; echo "done $L"; }
for spec in "$@"; do
  case $spec in
    rfx)        run D1_rfx GRD_BIN=$STOCK ;;
    sw444)      run D2_sw444 GRD_BIN=$NEW ;;
    hw420)      run D3_hw420 GRD_BIN=$NEW HELPER=$H GRD_ENV=GRD_AVC_HW_AVC420=1 ;;
    hw444)      run D4_hw444 GRD_BIN=$NEW HELPER=$H ;;
    hw444dual)  run D4b_hw444_dual GRD_BIN=$NEW HELPER=$H GRD_ENV=GRD_AVC_HW_DUAL_FRAMES=1 ;;
    hw420_1440) run D3_hw420_1440 GRD_BIN=$NEW HELPER=$H GRD_ENV=GRD_AVC_HW_AVC420=1 RES=2560x1440 ;;
    hw444_1440) run D4_hw444_1440 GRD_BIN=$NEW HELPER=$H RES=2560x1440 ;;
    hw444dual_1440) run D4b_hw444_dual_1440 GRD_BIN=$NEW HELPER=$H GRD_ENV=GRD_AVC_HW_DUAL_FRAMES=1 RES=2560x1440 ;;
    sw444_1440) run D2_sw444_1440 GRD_BIN=$NEW RES=2560x1440 ;;
    rfx_1440)   run D1_rfx_1440 GRD_BIN=$STOCK RES=2560x1440 ;;
    fault)      run E1_fault_dual GRD_BIN=$NEW HELPER=$H GRD_ENV=GRD_AVC_HW_DUAL_FRAMES=1 FAULT_AT=3 ;;
    fault2)     run E2_fault GRD_BIN=$NEW HELPER=$H FAULT_AT=3 ;;
    recycle)    run E3_recycle150 GRD_BIN=$NEW HELPER=$H GRD_ENV=GRD_AVC_HW_RECYCLE_FRAMES=150 ;;
  esac
done
