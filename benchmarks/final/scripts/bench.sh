#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# final-accept/bench.sh <label> : Part A benchmark run. Copy of fastinfra/frdp_fast.sh (same workload: Chrome
# auto-scrolling page.html + anim_small.py GTK app, same warm-ups 6 s / 8 s / 5 s) with these changes:
#  - production context: started by svc-run.sh (systemd user manager, live-session variables stripped),
#    CPU-rendered server shell and apps (GALLIUM_DRIVER unset; SERVER_G=GALLIUM_DRIVER=d3d12 for the d3d12 series)
#  - private socket wayland-fabench, output in final-accept/runs/<label>
#  - measurement by sample.py: per-process /proc cputime, RSS, fds, server TCP socket bytes (ss), client frame
#    timestamps -> metrics.json
# env: GRD_BIN, HELPER ("none" = unset), GRD_ENV, RES, DUR, GFX, SERVER_G
SD=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)   # benchmarks/final/scripts
TESTS_DIR=$(cd "$SD/../../../tests" && pwd); . "$TESTS_DIR/lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
# The suite passes a dedicated runtime directory. Existing manual runs keep their current runtime location.
export XDG_RUNTIME_DIR=${GPUPV_TEST_RUNTIME_DIR:-${XDG_RUNTIME_DIR:-/run/user/$UID}}
if [ -n "$(ss -Hltn "sport = :$GPUPV_TEST_PORT")" ]; then
  echo "Test port $GPUPV_TEST_PORT is busy" >&2
  exit 1
fi

OUT=${BENCH_OUT:-$GPUPV_WORK/final-accept}   # run outputs go to $OUT/runs/<label>
L=$1; B=$GPUPV_WORK; FA=$SD; O=$OUT/runs/$L; rm -rf $O; mkdir -p $O
GRD_BIN=${GRD_BIN:-${GPUPV_GRD_BIN:-$B/build/grd-next/src/gnome-remote-desktop-daemon}}; HELPER=${HELPER-${GPUPV_HELPER_WRAPPER:-$B/helper-next/helper-bwrap.sh}}; [ "$HELPER" = none ] && HELPER=
RES=${RES:-1920x1080}; DUR=${DUR:-50}
G=${SERVER_G:--u GALLIUM_DRIVER}
env | grep -E '^(DISPLAY|WAYLAND_DISPLAY|XDG_RUNTIME_DIR|GALLIUM_DRIVER|LIBVA_DRIVER_NAME|GSK_RENDERER|GPUPV_TEST_PORT)=' > "$O/effective_env"
env | grep -E "^(GRD_BIN|HELPER|GRD_ENV|RES|DUR|GFX|SERVER_G)=" > $O/env
echo "label=$(cat /proc/self/attr/current 2>/dev/null)" >> $O/env
cat /proc/loadavg > $O/load_before; cat /proc/pressure/cpu >> $O/load_before
CL=${GPUPV_FREERDP_BIN:-$B/prefix-freerdp/bin/sdl-freerdp}
RD=${XDG_RUNTIME_DIR:-/run/user/$UID}
poll() { local to=$1; shift; local t0=$(date +%s%N); while ! eval "$@"; do [ $(( ($(date +%s%N) - t0) / 1000000 )) -ge $((to * 1000)) ] && { echo "TIMEOUT $to s: $*" >> $O/readiness; return 1; }; sleep 0.1; done; echo "ready after $(( ($(date +%s%N) - t0) / 1000000 )) ms: $*" >> $O/readiness; }
env $G gnome-shell --headless --wayland-display wayland-fabench --no-x11 > $O/shell.log 2>&1 &
SP=$!
poll 20 "[ -S $RD/wayland-fabench ]" || { kill "$SP" 2>/dev/null; exit 1; }; sleep 1.5
env -u GALLIUM_DRIVER -u LIBVA_DRIVER_NAME -u GSK_RENDERER ${HELPER:+GRD_AVC_HW_HELPER=$HELPER} $GRD_ENV G_MESSAGES_DEBUG=all \
  XDG_DATA_HOME=$GRD_TEST_DATA_DIR $GRD_BIN --headless --rdp-port "$GPUPV_TEST_PORT" > $O/grd.log 2>&1 &
GP=$!
echo $GP > $O/grd.pid; python3 $TESTS_DIR/fault/procmon.py $GP $O &
poll 15 "ss -Hltnp 'sport = :$GPUPV_TEST_PORT' | grep -Fq 'pid=$GP,'" ||
  { kill "$GP" "$SP" 2>/dev/null; exit 1; }
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy LD_LIBRARY_PATH=${GPUPV_FREERDP_LIB:-$B/prefix-freerdp/lib} setsid $CL /v:127.0.0.1:$GPUPV_TEST_PORT /u:$RDP_TEST_USER "/p:$(cat "$RDP_TEST_PASSWORD_FILE")" \
  /cert:ignore /size:$RES ${GFX:-/gfx:AVC444:on} /network:lan -clipboard /audio-mode:2 /log-level:INFO \
  "/log-filters:com.freerdp.channels.rdpgfx.client:TRACE" > $O/client.log 2>&1 &
CP=$!
sleep 6
WAYLAND_DISPLAY=wayland-fabench XDG_SESSION_TYPE=wayland env $G setsid ${GPUPV_CHROME:-/opt/google/chrome/chrome} --user-data-dir=$O/prof_$L --no-first-run \
  --password-store=basic --no-default-browser-check --start-maximized file://$TESTS_DIR/pix/page.html > $O/chrome.log 2>&1 &
HP=$!
sleep 8
WAYLAND_DISPLAY=wayland-fabench GDK_BACKEND=wayland env $G python3 $TESTS_DIR/pix/anim_small.py > $O/app.log 2>&1 &
AP=$!
sleep 5
grep -c d3d12 /proc/$SP/maps > $O/shell_d3d12_maps 2>/dev/null
python3 $FA/sample.py $O $DUR $SP $GP $HP $AP $CP > $O/sample.log 2>&1
echo "alive_end: shell=$(kill -0 $SP 2>/dev/null && echo y || echo N) service=$(kill -0 $GP 2>/dev/null && echo y || echo N) client=$(kill -0 $CP 2>/dev/null && echo y || echo N) chrome=$(kill -0 $HP 2>/dev/null && echo y || echo N)" > $O/alive
kill $AP 2>/dev/null; kill -- -$HP 2>/dev/null; kill -- -$CP 2>/dev/null; sleep 2; kill $GP 2>/dev/null; $TESTS_DIR/fault/waitexit.sh $GP 15 "final SIGTERM" >> $O/shutdown; sleep 4; kill $SP 2>/dev/null; wait 2>/dev/null
rm -rf $O/prof_$L
rm -f "$XDG_RUNTIME_DIR"/wayland-fabench*
python3 $FA/analyze.py $O > $O/metrics.txt 2>&1
