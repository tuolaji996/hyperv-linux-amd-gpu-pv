#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# runB.sh : Part B settled-picture PSNR, one run per config per resolution, production context (as batch_svc.sh).
SD=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)   # benchmarks/final/scripts
: "${GPUPV_WORK:?set GPUPV_WORK (see tests/README.md)}"; OUT=${BENCH_OUT:-$GPUPV_WORK/final-accept}
FA=$SD; STOCK=/usr/libexec/gnome-remote-desktop-daemon
H=$GPUPV_WORK/helper-next/helper-bwrap.sh
for res in 1920x1080 2560x1440; do for c in ${CFGS:-rfx x264 hw420 hw444}; do
  [ -e $OUT/STOP ] && exit 0
  case $c in rfx) X="GRD_BIN=$STOCK HELPER=none GFX=/gfx";; x264) X="HELPER=none";; hw420) X="HELPER=$H GRD_ENV=GRD_AVC_HW_AVC420=1";; hw444) X="HELPER=$H";; esac
  L=B_pix_${c}_${res#*x}; [ -s $OUT/runs/$L/summary.txt ] && continue
  eval "$FA/svc-run.sh env SERVER_G='-u GALLIUM_DRIVER' RES=$res MOTION=6 $X $FA/fpix.sh $L" > /dev/null 2>&1
  rm -f /run/user/$UID/gnome-shell-disable-extensions /run/user/$UID/wayland-pix*
  echo "$(date +%T) $L $(grep -E 'coloured text|1-px|whole screen' $OUT/runs/$L/summary.txt | tr -s ' ' | tr '\n' '|')"
  echo "   live: $(systemctl --user is-active org.gnome.Shell@ubuntu.service gnome-remote-desktop-headless.service | tr '\n' ' ') testprocs: $(pgrep -c -x grd-vaenc-next)/$(pgrep -c -x sdl-freerdp)"
done; done
