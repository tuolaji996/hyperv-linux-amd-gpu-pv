#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# frdp_fast.sh: copy of next-tests/fault/frdp.sh (benchmark / long-run harness) with readiness polling for the
# two pure start-up waits only: "sleep 7" (shell start) -> wait for the Wayland socket + 1.5 s, "sleep 4" (daemon
# start) -> wait for "Server bound to TCP port". The workload warm-ups (6 s client->Chrome, 8 s Chrome->app, 5 s
# app->measure) and the measurement window DUR are unchanged, so cpu/fps/bitrate numbers stay comparable with the
# earlier runs. Cleanup removes only wayland-gputest*. Run benchmarks through bench_lock.sh (exclusive machine).
# FAST=0 restores the fixed sleeps.
# frdp.sh: copy of ../rdp4.sh for the fault campaign: output in results/next/fault/runs/<label>/, process monitor,
# FAULT_SCRIPT=<path> (run as <path> <daemon pid> <out dir>) instead of the pkill based FAULT schedule.
# Isolated end-to-end RDP benchmark on port 3391 (never touches the live service on 3389).
# Workload: Chrome auto-scrolling an animated page + a small animated GTK app, GPU (d3d12) desktop.
# env: GRD_BIN (daemon to test)  HELPER (path for GRD_AVC_HW_HELPER or empty)  RES  DUR  GFX (client /gfx option)
# rdp4.sh (copy of rdp3.sh for the AVC444 work): + GRD_ENV (extra env for the service), output in out444/,
#   helper fd/pid sampling ($O/helpers), marker-file cleanup at the end.
# arg: label.   Run as:  dbus-run-session -- ./rdp3.sh <label>   from $GPUPV_WORK
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
L=$1; B=$GPUPV_WORK; R=$B/results/next/fault/runs/$L; rm -rf $R; mkdir -p $R; O=$R
GRD_BIN=${GRD_BIN:-$B/build/grd-next/src/gnome-remote-desktop-daemon}; HELPER=${HELPER-$B/helper-next/helper-ns.sh}; [ "$HELPER" = none ] && HELPER=
env | grep -E "^(HELPER|GRD_ENV|RES|DUR|GFX|FAULT_SCRIPT)=" > $R/env
CL=$B/prefix-freerdp/bin/sdl-freerdp
G=GALLIUM_DRIVER=d3d12
RD=${XDG_RUNTIME_DIR:-/run/user/$UID}
poll() { local to=$1; shift; local t0=$(date +%s%N); while ! eval "$@"; do [ $(( ($(date +%s%N) - t0) / 1000000 )) -ge $((to * 1000)) ] && { echo "TIMEOUT $to s: $*" >> $O/readiness; return 1; }; sleep 0.1; done; echo "ready after $(( ($(date +%s%N) - t0) / 1000000 )) ms: $*" >> $O/readiness; }
env $G gnome-shell --headless --wayland-display wayland-gputest --no-x11 > $O/shell.log 2>&1 &
SP=$!
if [ "${FAST:-1}" = 1 ]; then poll 20 "[ -S $RD/wayland-gputest ]"; sleep 1.5; else sleep 7; fi
env -u GALLIUM_DRIVER -u LIBVA_DRIVER_NAME -u GSK_RENDERER ${HELPER:+GRD_AVC_HW_HELPER=$HELPER} $GRD_ENV G_MESSAGES_DEBUG=all \
  XDG_DATA_HOME=$GRD_TEST_DATA_DIR $GRD_BIN --headless --rdp-port 3391 > $O/grd.log 2>&1 &
GP=$!
echo $GP > $O/grd.pid; python3 $TESTS_DIR/fault/procmon.py $GP $O &
if [ "${FAST:-1}" = 1 ]; then poll 15 "grep -q 'Server bound to TCP port 3391' $O/grd.log"; else sleep 4; fi
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy LD_LIBRARY_PATH=$B/prefix-freerdp/lib setsid $CL /v:127.0.0.1:3391 /u:$RDP_TEST_USER "/p:$(cat "$RDP_TEST_PASSWORD_FILE")" \
  /cert:ignore /size:$RES ${GFX:-/gfx:AVC444:on} /network:lan -clipboard /audio-mode:2 /log-level:INFO \
  "/log-filters:com.freerdp.channels.rdpgfx.client:TRACE" > $O/client.log 2>&1 &
CP=$!
sleep 6
WAYLAND_DISPLAY=wayland-gputest XDG_SESSION_TYPE=wayland env $G setsid /opt/google/chrome/chrome --user-data-dir=$O/prof_$L --no-first-run \
  --no-default-browser-check --start-maximized file://$TESTS_DIR/pix/page.html > $O/chrome.log 2>&1 &
HP=$!
sleep 8
WAYLAND_DISPLAY=wayland-gputest GDK_BACKEND=wayland env $G python3 $TESTS_DIR/pix/anim_small.py > $O/app.log 2>&1 &
AP=$!
sleep 5
rss() { awk '/VmRSS/{print int($2/1024)}' /proc/$1/status 2>/dev/null; }
cpu() { awk '{print $14+$15}' /proc/$1/stat 2>/dev/null; }
tree() { local t=0 c; for k in $1 $(pgrep -P $1) $(for q in $(pgrep -P $1); do pgrep -P $q; done); do c=$(cpu $k); t=$((t+${c:-0})); done; echo $t; }
grp() { local t=0 c; for k in $(pgrep -g $1); do c=$(cpu $k); t=$((t+${c:-0})); done; echo $t; }
T0=$(date +%s.%N); s0=$(cpu $SP); g0=$(tree $GP); a0=$(cpu $AP); h0=$(grp $HP); c0=$(grp $CP); r0=$(rss $SP); gr0=$(rss $GP); B0=$(awk '/lo:/{print $2}' /proc/net/dev)
date +%s.%N > $O/t_page; date +%s.%N > $O/t_measure_start
[ -n "$FAULT_SCRIPT" ] && { $FAULT_SCRIPT $GP $O > $O/fault_script.log 2>&1 & }
( while kill -0 $GP 2>/dev/null; do for h in $(pgrep -P $GP -x grd-vaenc-next); do echo "$(date +%T.%N | cut -c1-12) $h $(ls /proc/$h/fd 2>/dev/null | wc -l)"; done; sleep 2; done ) > $O/helpers 2>/dev/null &
sleep $DUR
T1=$(date +%s.%N); s1=$(cpu $SP); g1=$(tree $GP); a1=$(cpu $AP); h1=$(grp $HP); c1=$(grp $CP); r1=$(rss $SP); gr1=$(rss $GP); B1=$(awk '/lo:/{print $2}' /proc/net/dev)
python3 -c "
dt=$T1-$T0; hz=100
print('cpu_cores: desktop=%.2f encoder(service+helper)=%.2f chrome=%.2f gtk_app=%.2f server_total=%.2f | test_client=%.2f' % (($s1-$s0)/hz/dt, ($g1-$g0)/hz/dt, ($h1-$h0)/hz/dt, ($a1-$a0)/hz/dt, ($s1-$s0+$g1-$g0+$h1-$h0+$a1-$a0)/hz/dt, ($c1-$c0)/hz/dt))
print('memory_mb: desktop %d -> %d   service %d -> %d' % ($r0,$r1,$gr0,$gr1))
print('network_mbit_s=%.1f' % (($B1-$B0)*8/dt/1e6))"
date +%s.%N > $O/t_measure_end
echo "alive_end: shell=$(kill -0 $SP 2>/dev/null && echo y || echo N) service=$(kill -0 $GP 2>/dev/null && echo y || echo N) client=$(kill -0 $CP 2>/dev/null && echo y || echo N) chrome=$(kill -0 $HP 2>/dev/null && echo y || echo N)"
kill $AP 2>/dev/null; kill -- -$HP 2>/dev/null; kill -- -$CP 2>/dev/null; sleep 2; kill $GP 2>/dev/null; $TESTS_DIR/fault/waitexit.sh $GP 15 "final SIGTERM" >> $O/shutdown; sleep 4; kill $SP 2>/dev/null; wait 2>/dev/null
rm -rf $O/prof_$L; python3 $TESTS_DIR/pix/cfps.py $O/client.log $DUR > $O/cfps.txt 2>&1
rm -f /run/user/$UID/wayland-gputest*
