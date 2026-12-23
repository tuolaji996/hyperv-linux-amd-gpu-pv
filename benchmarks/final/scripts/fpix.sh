#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# final-accept copy of next-tests/fault/fpix.sh: only the output directory changed (final-accept/runs/<label>).
# Fault-injection variant of pix/pixtest.sh (copy; original untouched). Port 3391, private sessions only.
# usage: fpix.sh <label>   (output in $OUT/runs/<label>/)
# env (as pixtest.sh): GRD_BIN (default: build/grd-next daemon), HELPER (default helper-next/helper-ns.sh; "none" = unset),
#   GRD_ENV, RES, GFX, MOTION, SHOTS
# fault env (all times in seconds relative to t_page = page loaded, motion runs t_page .. t_page+MOTION):
#   FAULTS="<t>:<SIG>[:<target>] ..."  e.g. "3:STOP" "2.5:KILL 9:STOP".  target: oldest (default) = oldest
#            grd-vaenc-next descendant of the TEST daemon only (never pkill), newest = newest one
#   FAULT_SCRIPT=<path>    run in background as  <path> <daemon pid> <out dir>  once t_page exists
#   ARM_AT=<t>             create $O/arm (tap.py fault trigger) at t
#   TERM_GRD_AT=<t>        SIGTERM the test daemon at t, measure how long it takes to exit ($O/shutdown)
#   RECONNECT="<t>:<gap>"  client side: kill the client at t, start it again <gap> s later
#   CHROME_FLAGS=...      extra Chrome options (e.g. --disable-gpu: the d3d12 Chrome GPU process dies when the RDP
#                          virtual monitor is replaced on reconnect/resize, which ends the workload)
#   CLIENT_FLAGS=...      extra sdl-freerdp options for the (first) client, e.g. +dynamic-resolution
#   RESIZE_AT="<t>:<gdctl set args>"  client side: change the client monitor (e.g. --transform 90) at t
#   CLIENT2_RES=WxH        with RECONNECT: the second client connects with this /size (window, not fullscreen)
SD=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)   # benchmarks/final/scripts
TESTS_DIR=$(cd "$SD/../../../tests" && pwd); . "$TESTS_DIR/lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
# The suite passes a dedicated runtime directory. Existing manual runs keep their current runtime location.
export XDG_RUNTIME_DIR=${GPUPV_TEST_RUNTIME_DIR:-${XDG_RUNTIME_DIR:-/run/user/$UID}}
if [ -n "$(ss -Hltn "sport = :$GPUPV_TEST_PORT")" ]; then
  echo "Test port $GPUPV_TEST_PORT is busy" >&2
  exit 1
fi

OUT=${BENCH_OUT:-$GPUPV_WORK/final-accept}   # run outputs go to $OUT/runs/<label>
B=$GPUPV_WORK; P=$TESTS_DIR/pix; F=$TESTS_DIR/fault; L=$1; O=$OUT/runs/$L; rm -rf $O; mkdir -p $O
RES=${RES:-1920x1080}; MOTION=${MOTION:-6}; SHOTS=${SHOTS:-0.3,1.5,4}
GRD_BIN=${GRD_BIN:-${GPUPV_GRD_BIN:-$B/build/grd-next/src/gnome-remote-desktop-daemon}}
HELPER=${HELPER-${GPUPV_HELPER_WRAPPER:-$B/helper-next/helper-ns.sh}}; [ "$HELPER" = none ] && HELPER=
G=${SERVER_G-GALLIUM_DRIVER=d3d12}   # SERVER_G="-u GALLIUM_DRIVER": CPU-rendered server shell (as the live session)
PAGE=${PAGE:-$P/testpage.html}
LIM=$((MOTION + 90))
env | grep -E '^(GRD_BIN|HELPER|GRD_ENV|RES|GFX|MOTION|SHOTS|FAULTS|FAULT_SCRIPT|ARM_AT|TERM_GRD_AT|RECONNECT|CLIENT2_RES|PAGE|PAGE_Q|CLIENT_FLAGS|RESIZE_AT|CHROME_FLAGS)=' > $O/env

cat > $O/server.sh <<EOF
#!/bin/bash
env $G gnome-shell --headless --wayland-display wayland-pixsrv --no-x11 > $O/shell.log 2>&1 &
SP=\$!
sleep 7
env -u GALLIUM_DRIVER -u LIBVA_DRIVER_NAME -u GSK_RENDERER ${HELPER:+GRD_AVC_HW_HELPER=$HELPER} TAP_LOG_DIR=$O TAP_ARM=$O/arm $GRD_ENV G_MESSAGES_DEBUG=all \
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
UNTIL=\$(( \$(date +%s%3N) + 5000 + $MOTION * 1000 ))
chrome_run() { WAYLAND_DISPLAY=wayland-pixsrv XDG_SESSION_TYPE=wayland env $G setsid ${GPUPV_CHROME:-/opt/google/chrome/chrome} --user-data-dir=$O/prof\$1 --no-first-run \
  --password-store=basic --no-default-browser-check --kiosk --hide-scrollbars $CHROME_FLAGS "file://$PAGE?${PAGE_Q:+$PAGE_Q&}until=\$UNTIL" >> $O/chrome.log 2>&1 & echo \$! >> $O/chrome.pids; }
chrome_run 0
HP=\$(tail -1 $O/chrome.pids)
# Chrome exits when the RDP virtual monitor is replaced (reconnect); restart it so that session 2 has motion too
if [ -n "$RECONNECT" ]; then ( n=1; while [ \$(date +%s%3N) -lt \$((UNTIL - 3000)) ]; do sleep 0.3; kill -0 \$(tail -1 $O/chrome.pids) 2>/dev/null || { echo "\$(date +%s.%N) CHROME_RESPAWN \$n" >> $O/faults; chrome_run \$n; n=\$((n+1)); }; done ) & fi
sleep 5          # page load; motion is running now and stops exactly $MOTION s after t_page
date +%s.%N > $O/t_page
helpers() { local d=\$(pgrep -P \$GP) c; for c in \$d \$(for c in \$d; do pgrep -P \$c; done); do [ "\$(cat /proc/\$c/comm 2>/dev/null)" = grd-vaenc-next ] && echo "\$(awk '{print \$22}' /proc/\$c/stat) \$c"; done | sort -n | awk '{print \$2}'; }
for f in $FAULTS; do
  ( IFS=: read t sig tgt <<< "\$f"; sleep \$t
    if [ "\$tgt" = newest ]; then h=\$(helpers | tail -1); else h=\$(helpers | head -1); fi
    if [ -n "\$h" ]; then kill -\$sig \$h; echo "\$(date +%s.%N) \$sig \$h fault@\$t" >> $O/faults; else echo "\$(date +%s.%N) \$sig NONE fault@\$t" >> $O/faults; fi ) &
done
${FAULT_SCRIPT:+$FAULT_SCRIPT \$GP $O > $O/fault_script.log 2>&1 &}
${ARM_AT:+( sleep $ARM_AT; touch $O/arm; echo "\$(date +%s.%N) ARM" >> $O/faults ) &}
${TERM_GRD_AT:+( sleep $TERM_GRD_AT; echo "\$(date +%s.%N) SIGTERM daemon" >> $O/faults; kill -TERM \$GP; $F/waitexit.sh \$GP 30 "SIGTERM during run" >> $O/shutdown ) &}
sleep $MOTION    # motion finished
python3 $P/shot.py $O/src "$SHOTS" > $O/shot_src.log 2>&1
touch $O/server.done
while [ ! -e $O/client.done ] && [ ! -e $O/abort ]; do sleep 0.2; done
for c in \$(cat $O/chrome.pids); do kill -- -\$c 2>/dev/null; done; sleep 1
kill \$GP 2>/dev/null; $F/waitexit.sh \$GP 15 "final SIGTERM" >> $O/shutdown
kill -9 \$GP 2>/dev/null
sleep 4; kill \$SP 2>/dev/null; wait 2>/dev/null
EOF

cat > $O/client.sh <<EOF
#!/bin/bash
gnome-shell --headless --virtual-monitor $RES --wayland-display wayland-pixcli --no-x11 > $O/cshell.log 2>&1 &
SP=\$!
while [ ! -e $O/server.ready ]; do
  if [ -e $O/abort ]; then kill \$SP 2>/dev/null; wait 2>/dev/null; exit 1; fi
  sleep 0.2
done
sleep 5
run_client() { WAYLAND_DISPLAY=wayland-pixcli XDG_SESSION_TYPE=wayland SDL_VIDEODRIVER=wayland SDL_AUDIODRIVER=dummy LD_LIBRARY_PATH=${GPUPV_FREERDP_LIB:-$B/prefix-freerdp/lib} \
  exec setsid ${GPUPV_FREERDP_BIN:-$B/prefix-freerdp/bin/sdl-freerdp} /v:127.0.0.1:$GPUPV_TEST_PORT /u:$RDP_TEST_USER "/p:\$(cat $RDP_TEST_PASSWORD_FILE)" /cert:ignore "\$@" \
  ${GFX:-/gfx:AVC444:on} /network:lan -clipboard /audio-mode:2 /log-level:INFO \
  "/log-filters:com.freerdp.channels.rdpgfx.client:TRACE" ; }
date +%s.%N > $O/t_client_start
run_client /size:$RES +f $CLIENT_FLAGS > $O/client.log 2>&1 &
CP=\$!
sleep 3
touch $O/client.connected
while [ ! -e $O/t_page ]; do sleep 0.1; done
if [ -n "$RESIZE_AT" ]; then
  ( IFS=: read rt rargs <<< "$RESIZE_AT"
    python3 -c "import time; time.sleep(max(0, float(open('$O/t_page').read()) + \$rt - time.time()))"
    echo "\$(date +%s.%N) RESIZE gdctl set \$rargs" >> $O/faults; gdctl set \$rargs >> $O/resize.log 2>&1; gdctl show >> $O/resize.log 2>&1 ) &
fi
if [ -n "$RECONNECT" ]; then
  IFS=: read rt rg <<< "$RECONNECT"
  python3 -c "import time; time.sleep(max(0, float(open('$O/t_page').read()) + \$rt - time.time()))"
  echo "client1 alive before reconnect: \$(kill -0 \$CP 2>/dev/null && echo yes || echo no)" > $O/client_alive
  date +%s.%N > $O/t_client_kill; kill -- -\$CP 2>/dev/null; sleep \$rg
  date +%s.%N > $O/t_client2_start
  if [ -n "$CLIENT2_RES" ]; then run_client /size:$CLIENT2_RES > $O/client2.log 2>&1 & else run_client /size:$RES +f > $O/client2.log 2>&1 & fi
  CP=\$!
fi
python3 -c "import time; time.sleep(max(0, float(open('$O/t_page').read()) + $MOTION - time.time()))"
python3 $P/shot.py $O/dec "$SHOTS" > $O/shot_dec.log 2>&1
while [ ! -e $O/server.done ]; do sleep 0.2; done
echo "client alive at end: \$(kill -0 \$CP 2>/dev/null && echo yes || echo no)" >> $O/client_alive
touch $O/client.done
kill -- -\$CP 2>/dev/null; sleep 1; kill \$SP 2>/dev/null; wait 2>/dev/null
EOF
chmod +x $O/server.sh $O/client.sh
( sleep $((MOTION + 75)); touch $O/abort ) > /dev/null 2>&1 & WD=$!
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
sleep 4   # procmon writes leftover 3 s after the daemon exited
rm -rf $O/prof*; rm -f "$XDG_RUNTIME_DIR"/wayland-gputest* "$XDG_RUNTIME_DIR"/wayland-pix*
i=0; for t in ${SHOTS//,/ }; do
  if [ -s $O/src-$i.png ] && [ -s $O/dec-$i.png ]; then echo "-- ${t}s after motion stopped"; python3 $F/align.py $O/src-$i.png $O/dec-$i.png $O/deca-$i.png; python3 $F/compare.py $O/src-$i.png $O/deca-$i.png $O/crop$i; else echo "-- shot $i missing"; fi
  i=$((i+1)); done > $O/psnr.txt 2>&1
python3 $F/summarize.py $O > $O/summary.txt 2>&1
cat $O/summary.txt
