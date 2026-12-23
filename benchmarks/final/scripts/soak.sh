#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# final-accept/soak.sh <label> : Part C soak (structure of next-tests/fault/fpix.sh: private server shell + private
# client shell for screenshots, port 3391). Run through svc-run.sh (production context). Default recycle settings.
# Workload: Chrome --kiosk soak.html (phases of 300 s: scroll 40, idle 30, anim 40, idle 20, ctext 10 Hz 40,
# ctext 1 Hz 40, GTK window over static page 30, idle 60) x CYCLES, then 60 s final idle.
# Settled screenshot pairs (server src / client dec) 20 s into the idle60 phase of cycles 2, 4, 6 and at the end.
# env: CYCLES (6), RES (1920x1080), HELPER (bwrap wrapper), GRD_ENV, SERVER_G ("-u GALLIUM_DRIVER" = CPU shell)
SD=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)   # benchmarks/final/scripts
TESTS_DIR=$(cd "$SD/../../../tests" && pwd); . "$TESTS_DIR/lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
# The suite passes a dedicated runtime directory. Existing manual runs keep their current runtime location.
export XDG_RUNTIME_DIR=${GPUPV_TEST_RUNTIME_DIR:-${XDG_RUNTIME_DIR:-/run/user/$UID}}
if [ -n "$(ss -Hltn "sport = :$GPUPV_TEST_PORT")" ]; then
  echo "Test port $GPUPV_TEST_PORT is busy" >&2
  exit 1
fi

OUT=${BENCH_OUT:-$GPUPV_WORK/final-accept}   # run outputs go to $OUT/runs/<label>
B=$GPUPV_WORK; FA=$SD; P=$TESTS_DIR/pix; F=$TESTS_DIR/fault; L=$1; O=$OUT/runs/$L; rm -rf $O; mkdir -p $O
RES=${RES:-1920x1080}; CYCLES=${CYCLES:-6}
GRD_BIN=${GRD_BIN:-${GPUPV_GRD_BIN:-$B/build/grd-next/src/gnome-remote-desktop-daemon}}
HELPER=${HELPER-${GPUPV_HELPER_WRAPPER:-$B/helper-next/helper-bwrap.sh}}; [ "$HELPER" = none ] && HELPER=
G=${SERVER_G--u GALLIUM_DRIVER}
TOTAL=$((CYCLES * 300 + 60))
LIM=$((TOTAL + 150))
env | grep -E '^(DISPLAY|WAYLAND_DISPLAY|XDG_RUNTIME_DIR|GALLIUM_DRIVER|LIBVA_DRIVER_NAME|GSK_RENDERER|GPUPV_TEST_PORT)=' > "$O/effective_env"
env | grep -E '^(GRD_BIN|HELPER|GRD_ENV|RES|CYCLES|SERVER_G)=' > $O/env
cat /proc/loadavg > $O/load_before; cat /proc/pressure/cpu >> $O/load_before
# shot times (s after START): cycles 2,4,6 at 260 s into the cycle, final at TOTAL-30
SHOTS=""; for c in 1 3 5; do [ $c -lt $CYCLES ] && SHOTS="$SHOTS $((c * 300 + 260))"; done; SHOTS="$SHOTS $((TOTAL - 30))"
echo "$SHOTS" > $O/shot_times

cat > $O/server.sh <<EOF
#!/bin/bash
env $G gnome-shell --headless --wayland-display wayland-fasrv --no-x11 > $O/shell.log 2>&1 &
SP=\$!
sleep 7
env -u GALLIUM_DRIVER -u LIBVA_DRIVER_NAME -u GSK_RENDERER ${HELPER:+GRD_AVC_HW_HELPER=$HELPER} $GRD_ENV G_MESSAGES_DEBUG=all \
  XDG_DATA_HOME=$GRD_TEST_DATA_DIR $GRD_BIN --headless --rdp-port "$GPUPV_TEST_PORT" > $O/grd.log 2>&1 &
GP=\$!
echo \$GP > $O/grd.pid
python3 $F/procmon.py \$GP $O &
for ((attempt=0; attempt<150; attempt++)); do
  if ss -Hltnp 'sport = :$GPUPV_TEST_PORT' | grep -Fq "pid=\$GP,"; then
    touch $O/server.ready
    break
  fi
  if ! kill -0 \$GP 2>/dev/null; then break; fi
  sleep 0.1
done
if [ ! -e $O/server.ready ]; then
  touch $O/abort
  kill \$GP \$SP 2>/dev/null
  wait 2>/dev/null
  exit 1
fi
while [ ! -e $O/client.connected ] && [ ! -e $O/abort ]; do sleep 0.2; done
sleep 4
START=\$(( \$(date +%s%3N) + 6000 ))
echo \$START > $O/start_ms
WAYLAND_DISPLAY=wayland-fasrv XDG_SESSION_TYPE=wayland env $G setsid ${GPUPV_CHROME:-/opt/google/chrome/chrome} --user-data-dir=$O/prof --no-first-run \
  --password-store=basic --no-default-browser-check --kiosk --hide-scrollbars "file://$FA/soak.html?start=\$START&cycles=$CYCLES" >> $O/chrome.log 2>&1 &
HP=\$!
sleep 1
grep -c d3d12 /proc/\$SP/maps > $O/shell_d3d12_maps 2>/dev/null
python3 $FA/sample.py $O 0 \$SP \$GP \$HP 0 \$(cat $O/client.pgid) 10 > $O/sample.log 2>&1 &
at() { python3 -c "import time; time.sleep(max(0, \$START/1000 + \$1 - time.time()))"; }
# GTK window phase (210..240 s of every cycle)
( for c in \$(seq 0 $((CYCLES - 1))); do at \$((c * 300 + 210)); echo "\$(date +%s.%N) GTK_OPEN \$c" >> $O/events
    WAYLAND_DISPLAY=wayland-fasrv GDK_BACKEND=wayland env $G python3 $TESTS_DIR/pix/anim_small.py >> $O/app.log 2>&1 & A=\$!
    at \$((c * 300 + 240)); kill \$A; wait \$A 2>/dev/null; echo "\$(date +%s.%N) GTK_CLOSE \$c" >> $O/events; done ) &
i=0; for s in $SHOTS; do at \$s; date +%s.%N >> $O/t_shot_src; python3 $P/shot.py $O/src-\$i 0 >> $O/shot_src.log 2>&1; i=\$((i+1)); done
at $TOTAL
touch $O/server.done
while [ ! -e $O/client.done ] && [ ! -e $O/abort ]; do sleep 0.2; done
kill -- -\$HP 2>/dev/null; sleep 1
kill \$GP 2>/dev/null; $F/waitexit.sh \$GP 15 "final SIGTERM" >> $O/shutdown
kill -9 \$GP 2>/dev/null
sleep 4; kill \$SP 2>/dev/null; wait 2>/dev/null
EOF

cat > $O/client.sh <<EOF
#!/bin/bash
gnome-shell --headless --virtual-monitor $RES --wayland-display wayland-facli --no-x11 > $O/cshell.log 2>&1 &
SP=\$!
while [ ! -e $O/server.ready ]; do
  if [ -e $O/abort ]; then kill \$SP 2>/dev/null; wait 2>/dev/null; exit 1; fi
  sleep 0.2
done
sleep 5
date +%s.%N > $O/t_client_start
WAYLAND_DISPLAY=wayland-facli XDG_SESSION_TYPE=wayland SDL_VIDEODRIVER=wayland SDL_AUDIODRIVER=dummy LD_LIBRARY_PATH=${GPUPV_FREERDP_LIB:-$B/prefix-freerdp/lib} \
  setsid ${GPUPV_FREERDP_BIN:-$B/prefix-freerdp/bin/sdl-freerdp} /v:127.0.0.1:$GPUPV_TEST_PORT /u:$RDP_TEST_USER "/p:\$(cat $RDP_TEST_PASSWORD_FILE)" /cert:ignore /size:$RES +f \
  /gfx:AVC444:on /network:lan -clipboard /audio-mode:2 /log-level:INFO "/log-filters:com.freerdp.channels.rdpgfx.client:TRACE" > $O/client.log 2>&1 &
CP=\$!
echo \$CP > $O/client.pgid
sleep 3
touch $O/client.connected
while [ ! -e $O/start_ms ]; do sleep 0.2; done
START=\$(cat $O/start_ms)
at() { python3 -c "import time; time.sleep(max(0, \$START/1000 + \$1 - time.time()))"; }
i=0; for s in $SHOTS; do at \$s; date +%s.%N >> $O/t_shot_dec; python3 $P/shot.py $O/dec-\$i 0 >> $O/shot_dec.log 2>&1; i=\$((i+1)); done
while [ ! -e $O/server.done ]; do sleep 0.2; done
echo "client alive at end: \$(kill -0 \$CP 2>/dev/null && echo yes || echo no)" >> $O/client_alive
touch $O/client.done
kill -- -\$CP 2>/dev/null; sleep 1; kill \$SP 2>/dev/null; wait 2>/dev/null
EOF
chmod +x $O/server.sh $O/client.sh
( sleep $((TOTAL + 120)); touch $O/abort ) > /dev/null 2>&1 & WD=$!
timeout "$LIM" dbus-run-session ${GPUPV_DBUS_CONFIG:+--config-file="$GPUPV_DBUS_CONFIG"} -- "$O/client.sh" 2>"$O/client-session.log" &
client_session=$!
server_rc=0
timeout "$LIM" dbus-run-session ${GPUPV_DBUS_CONFIG:+--config-file="$GPUPV_DBUS_CONFIG"} -- "$O/server.sh" 2>"$O/server-session.log" || server_rc=$?
client_rc=0
wait "$client_session" || client_rc=$?
pkill -P "$WD" 2>/dev/null
kill "$WD" 2>/dev/null
if [ "$server_rc" != 0 ] || [ "$client_rc" != 0 ] || [ -e "$O/abort" ]; then
  echo "Isolated RDP session failed; see $O" >&2
  exit 1
fi
sleep 4
rm -rf $O/prof*; rm -f "$XDG_RUNTIME_DIR"/wayland-fasrv* "$XDG_RUNTIME_DIR"/wayland-facli*
i=0; for s in $SHOTS; do
  if [ -s $O/src-$i-0.png ] && [ -s $O/dec-$i-0.png ]; then echo "-- shot $i at START+${s}s"; python3 $F/align.py $O/src-$i-0.png $O/dec-$i-0.png $O/deca-$i.png; python3 $F/compare.py $O/src-$i-0.png $O/deca-$i.png $O/crop$i; else echo "-- shot $i missing"; fi
  i=$((i+1)); done > $O/psnr.txt 2>&1
