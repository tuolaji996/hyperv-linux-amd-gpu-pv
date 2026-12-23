#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# fpix_fast.sh: copy of next-tests/fault/fpix.sh (2026-11-28 22:15 version) with
#   (1) readiness polling instead of fixed start-up sleeps (FAST=1, default; FAST=0 = original fixed sleeps),
#   (2) instance parameters so that up to 2 rigs can run side by side for CORRECTNESS runs (INST/PORT),
#   (3) cleanup that only removes this instance's own Wayland sockets (the original removes wayland-pix* and
#       wayland-gputest*, which would break a concurrently running instance or the original batch).
# Test semantics are unchanged: same daemon env, same page/motion timing (page-load wait of 5 s and
# t_page/MOTION/SHOTS are kept exactly), same fault scheduling, same screenshots, same post-processing.
#
# usage: fpix_fast.sh <label>   (output in $OUTROOT/<label>/, default $GPUPV_WORK/results/next/fault/runs)
# extra env (fastinfra):
#   FAST=1|0          readiness polling (1) or the original fixed sleeps (0)
#   INST=0|1|2        instance number. INST=0 uses the original names (port 3391, wayland-pixsrv/pixcli, $GRD_TEST_DATA_DIR)
#                     and therefore must NOT run while the original harness runs. INST>=1 uses
#                     port 3400+INST, wayland-fsrv<INST>/wayland-fcli<INST>, a private copy of $GRD_TEST_DATA_DIR.
#   PORT=<n>          override the port (never 3389 = live service, never 3392 = clipboard test rig)
#   OUTROOT=<dir>     output root
#   SHELL_SETTLE=1.5  seconds to wait after the shell's Wayland socket appears (server and client shell)
#   CONNECT_SETTLE=2  seconds between "client got ResetGraphics"+1 s and Chrome start (original: 3 s + 4 s fixed)
# all other env exactly as fpix.sh (GRD_BIN HELPER GRD_ENV RES GFX MOTION SHOTS FAULTS FAULT_SCRIPT ARM_AT
#   TERM_GRD_AT RECONNECT CHROME_FLAGS CLIENT_FLAGS RESIZE_AT CLIENT2_RES PAGE PAGE_Q)
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
B=$GPUPV_WORK; P=$TESTS_DIR/pix; F=$TESTS_DIR/fault; L=$1
FAST=${FAST:-1}; INST=${INST:-0}
if [ "$INST" = 0 ]; then PORT=${PORT:-3391}; WSRV=wayland-pixsrv; WCLI=wayland-pixcli; GRDDATA=${GRDDATA:-$GRD_TEST_DATA_DIR}
else PORT=${PORT:-$((3400 + INST))}; WSRV=wayland-fsrv$INST; WCLI=wayland-fcli$INST
  GRDDATA=${GRDDATA:-$B/fastinfra/grd-test-data-$INST}; [ -d $GRDDATA ] || cp -a "$GRD_TEST_DATA_DIR" $GRDDATA; fi
case $PORT in 3389|3392) echo "refusing port $PORT (live service / clipboard test rig)"; exit 2;; esac
if ss -Hltn "sport = :$PORT" | grep -q .; then echo "port $PORT already in use - another rig instance is running"; exit 2; fi
OUTROOT=${OUTROOT:-$B/results/next/fault/runs}
O=$OUTROOT/$L; rm -rf $O; mkdir -p $O
RES=${RES:-1920x1080}; MOTION=${MOTION:-6}; SHOTS=${SHOTS:-0.3,1.5,4}
GRD_BIN=${GRD_BIN:-$B/build/grd-next/src/gnome-remote-desktop-daemon}
HELPER=${HELPER-$B/helper-next/helper-ns.sh}; [ "$HELPER" = none ] && HELPER=
G=GALLIUM_DRIVER=d3d12
PAGE=${PAGE:-$P/testpage.html}
LIM=$((MOTION + 90))
SHELL_SETTLE=${SHELL_SETTLE:-1.5}; CONNECT_SETTLE=${CONNECT_SETTLE:-2}
RD=${XDG_RUNTIME_DIR:-/run/user/$UID}
env | grep -E '^(GRD_BIN|HELPER|GRD_ENV|RES|GFX|MOTION|SHOTS|FAULTS|FAULT_SCRIPT|ARM_AT|TERM_GRD_AT|RECONNECT|CLIENT2_RES|PAGE|PAGE_Q|CLIENT_FLAGS|RESIZE_AT|CHROME_FLAGS|FAST|INST|PORT)=' > $O/env
echo "harness=fastinfra/fpix_fast.sh FAST=$FAST INST=$INST PORT=$PORT WSRV=$WSRV WCLI=$WCLI" >> $O/env
date +%s.%N > $O/t_harness_start

# waitfor <timeout s> <shell test>: poll every 0.1 s, log readiness time (or TIMEOUT, then continue) in $O/readiness
WAITFOR='waitfor() { local to=$1; shift; local t0=$(date +%s%N); while ! eval "$@"; do
  [ $(( ($(date +%s%N) - t0) / 1000000 )) -ge $((to * 1000)) ] && { echo "$(date +%T.%N) TIMEOUT $to s: $*" >> '$O'/readiness; return 1; }
  sleep 0.1; done; echo "$(date +%T.%N) ready after $(( ($(date +%s%N) - t0) / 1000000 )) ms: $*" >> '$O'/readiness; }'

if [ "$FAST" = 1 ]; then
  S_SHELL="waitfor 20 '[ -S $RD/$WSRV ]'; sleep $SHELL_SETTLE"
  S_GRD="waitfor 15 'grep -q \"Server bound to TCP port $PORT\" $O/grd.log'"
  C_SHELL="waitfor 20 '[ -S $RD/$WCLI ]'; sleep $SHELL_SETTLE"
  C_CONN="waitfor 15 'grep -q RecvResetGraphicsPdu $O/client.log'; sleep 1"
  S_CONN="sleep $CONNECT_SETTLE"; S_TEARDOWN=2
else
  S_SHELL="sleep 7"; S_GRD=":"; C_SHELL="sleep 5"; C_CONN="sleep 3"; S_CONN="sleep 4"; S_TEARDOWN=4
fi

cat > $O/server.sh <<EOF
#!/bin/bash
$WAITFOR
env $G gnome-shell --headless --wayland-display $WSRV --no-x11 > $O/shell.log 2>&1 &
SP=\$!
$S_SHELL
env -u GALLIUM_DRIVER -u LIBVA_DRIVER_NAME -u GSK_RENDERER ${HELPER:+GRD_AVC_HW_HELPER=$HELPER} TAP_LOG_DIR=$O TAP_ARM=$O/arm $GRD_ENV G_MESSAGES_DEBUG=all \
  XDG_DATA_HOME=$GRDDATA $GRD_BIN --headless --rdp-port $PORT > $O/grd.log 2>&1 &
GP=\$!
echo \$GP > $O/grd.pid
python3 $F/procmon.py \$GP $O &
$S_GRD
touch $O/server.ready
while [ ! -e $O/client.connected ] && [ ! -e $O/abort ]; do sleep 0.1; done
$S_CONN
UNTIL=\$(( \$(date +%s%3N) + 5000 + $MOTION * 1000 ))
chrome_run() { WAYLAND_DISPLAY=$WSRV XDG_SESSION_TYPE=wayland env $G setsid /opt/google/chrome/chrome --user-data-dir=$O/prof\$1 --no-first-run \
  --no-default-browser-check --kiosk --hide-scrollbars $CHROME_FLAGS "file://$PAGE?${PAGE_Q:+$PAGE_Q&}until=\$UNTIL" >> $O/chrome.log 2>&1 & echo \$! >> $O/chrome.pids; }
chrome_run 0
HP=\$(tail -1 $O/chrome.pids)
if [ -n "$RECONNECT" ]; then ( n=1; while [ \$(date +%s%3N) -lt \$((UNTIL - 3000)) ]; do sleep 0.3; kill -0 \$(tail -1 $O/chrome.pids) 2>/dev/null || { echo "\$(date +%s.%N) CHROME_RESPAWN \$n" >> $O/faults; chrome_run \$n; n=\$((n+1)); }; done ) & fi
sleep 5          # page load (unchanged); motion stops exactly $MOTION s after t_page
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
while [ ! -e $O/client.done ] && [ ! -e $O/abort ]; do sleep 0.1; done
for c in \$(cat $O/chrome.pids); do kill -- -\$c 2>/dev/null; done; sleep 1
kill \$GP 2>/dev/null; $F/waitexit.sh \$GP 15 "final SIGTERM" >> $O/shutdown
kill -9 \$GP 2>/dev/null
sleep $S_TEARDOWN; kill \$SP 2>/dev/null; wait 2>/dev/null
EOF

cat > $O/client.sh <<EOF
#!/bin/bash
$WAITFOR
gnome-shell --headless --virtual-monitor $RES --wayland-display $WCLI --no-x11 > $O/cshell.log 2>&1 &
SP=\$!
while [ ! -e $O/server.ready ]; do sleep 0.1; done
$C_SHELL
run_client() { WAYLAND_DISPLAY=$WCLI XDG_SESSION_TYPE=wayland SDL_VIDEODRIVER=wayland SDL_AUDIODRIVER=dummy LD_LIBRARY_PATH=$B/prefix-freerdp/lib \
  exec setsid $B/prefix-freerdp/bin/sdl-freerdp /v:127.0.0.1:$PORT /u:$RDP_TEST_USER "/p:\$(cat $RDP_TEST_PASSWORD_FILE)" /cert:ignore "\$@" \
  ${GFX:-/gfx:AVC444:on} /network:lan -clipboard /audio-mode:2 /log-level:INFO \
  "/log-filters:com.freerdp.channels.rdpgfx.client:TRACE" ; }
date +%s.%N > $O/t_client_start
run_client /size:$RES +f $CLIENT_FLAGS > $O/client.log 2>&1 &
CP=\$!
$C_CONN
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
while [ ! -e $O/server.done ]; do sleep 0.1; done
echo "client alive at end: \$(kill -0 \$CP 2>/dev/null && echo yes || echo no)" >> $O/client_alive
touch $O/client.done
kill -- -\$CP 2>/dev/null; sleep 1; kill \$SP 2>/dev/null; wait 2>/dev/null
EOF
chmod +x $O/server.sh $O/client.sh
( sleep $((MOTION + 75)); touch $O/abort ) > /dev/null 2>&1 & WD=$!
timeout $LIM dbus-run-session -- $O/client.sh 2>/dev/null &
timeout $LIM dbus-run-session -- $O/server.sh 2>/dev/null
wait %2 2>/dev/null; pkill -P $WD 2>/dev/null; kill $WD 2>/dev/null
# procmon writes $O/leftover 3 s after the daemon exited: wait for that file instead of a fixed 4 s
if [ "$FAST" = 1 ]; then for i in $(seq 60); do [ -e $O/leftover ] && break; sleep 0.1; done; else sleep 4; fi
rm -rf $O/prof*; rm -f $RD/$WSRV $RD/$WSRV.lock $RD/$WCLI $RD/$WCLI.lock
date +%s.%N > $O/t_harness_end
i=0; for t in ${SHOTS//,/ }; do
  if [ -s $O/src-$i.png ] && [ -s $O/dec-$i.png ]; then echo "-- ${t}s after motion stopped"; python3 $F/align.py $O/src-$i.png $O/dec-$i.png $O/deca-$i.png; python3 $F/compare.py $O/src-$i.png $O/deca-$i.png $O/crop$i; else echo "-- shot $i missing"; fi
  i=$((i+1)); done > $O/psnr.txt 2>&1
python3 $F/summarize.py $O > $O/summary.txt 2>&1
echo "harness wall clock: $(python3 -c "print('%.1f s' % (float(open('$O/t_harness_end').read()) - float(open('$O/t_harness_start').read())))") (FAST=$FAST INST=$INST PORT=$PORT)" >> $O/summary.txt
cat $O/summary.txt
