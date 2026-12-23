#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Pixel-correctness test (isolated, port 3391). Two private sessions:
#   server side: GPU (d3d12) headless desktop + the remote desktop service under test + Chrome kiosk on testpage.html
#   client side: plain (CPU) headless desktop showing the H.264-capable FreeRDP client fullscreen at 1:1
# Screenshots of both are taken at the same moments and compared pixel by pixel.
#
# usage: pixtest.sh <label>     env: GRD_BIN, HELPER (optional), GRD_ENV (extra env for the service, optional),
#        RES (default 1920x1080), GFX (client /gfx option, default /gfx:AVC444:on), MOTION (seconds of motion, default 6),
#        SHOTS (seconds after motion ends, default "0.3,1.5,4"), FAULT_AT (seconds after page load; SIGSTOP helper)
#        Motion runs from page load until exactly MOTION s after t_page (testpage.html?until=<epoch ms>);
#        before this fix it ended ~1 s after t_page, i.e. shots were taken ~5 s after motion stopped.
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
B=$GPUPV_WORK; P=$TESTS_DIR/pix; L=$1; O=$P/out/$L; rm -rf $O; mkdir -p $O
RES=${RES:-1920x1080}; MOTION=${MOTION:-6}; SHOTS=${SHOTS:-0.3,1.5,4}
G=GALLIUM_DRIVER=d3d12

cat > $O/server.sh <<EOF
#!/bin/bash
env $G gnome-shell --headless --wayland-display wayland-pixsrv --no-x11 > $O/shell.log 2>&1 &
SP=\$!
sleep 7
env -u GALLIUM_DRIVER -u LIBVA_DRIVER_NAME -u GSK_RENDERER ${HELPER:+GRD_AVC_HW_HELPER=$HELPER} $GRD_ENV G_MESSAGES_DEBUG=all \
  XDG_DATA_HOME=$GRD_TEST_DATA_DIR $GRD_BIN --headless --rdp-port 3391 > $O/grd.log 2>&1 &
GP=\$!
touch $O/server.ready
while [ ! -e $O/client.connected ] && [ ! -e $O/abort ]; do sleep 0.2; done
sleep 4
WAYLAND_DISPLAY=wayland-pixsrv XDG_SESSION_TYPE=wayland env $G setsid /opt/google/chrome/chrome --user-data-dir=$O/prof --no-first-run \
  --no-default-browser-check --kiosk --hide-scrollbars "file://$P/testpage.html?until=\$(( \$(date +%s%3N) + 5000 + $MOTION * 1000 ))" > $O/chrome.log 2>&1 &
HP=\$!
sleep 5          # page load; motion is running now and stops exactly $MOTION s after t_page
date +%s.%N > $O/t_page
${FAULT_AT:+( sleep $FAULT_AT; kill -STOP \$(pgrep -P \$GP -x grd-vaenc-next); date +%T.%N > $O/fault ) &}
sleep $MOTION    # motion finished
python3 $P/shot.py $O/src "$SHOTS" > $O/shot_src.log 2>&1
touch $O/server.done
while [ ! -e $O/client.done ] && [ ! -e $O/abort ]; do sleep 0.2; done
kill -- -\$HP 2>/dev/null; sleep 1; kill \$GP 2>/dev/null; sleep 2; kill \$SP 2>/dev/null; wait 2>/dev/null
EOF

cat > $O/client.sh <<EOF
#!/bin/bash
gnome-shell --headless --virtual-monitor $RES --wayland-display wayland-pixcli --no-x11 > $O/cshell.log 2>&1 &
SP=\$!
while [ ! -e $O/server.ready ]; do sleep 0.2; done
sleep 5
WAYLAND_DISPLAY=wayland-pixcli XDG_SESSION_TYPE=wayland SDL_VIDEODRIVER=wayland SDL_AUDIODRIVER=dummy LD_LIBRARY_PATH=$B/prefix-freerdp/lib \
  setsid $B/prefix-freerdp/bin/sdl-freerdp /v:127.0.0.1:3391 /u:$RDP_TEST_USER "/p:\$(cat $RDP_TEST_PASSWORD_FILE)" /cert:ignore /size:$RES +f \
  ${GFX:-/gfx:AVC444:on} /network:lan -clipboard /audio-mode:2 /log-level:INFO \
  "/log-filters:com.freerdp.channels.rdpgfx.client:TRACE" > $O/client.log 2>&1 &
CP=\$!
sleep 3
touch $O/client.connected
while [ ! -e $O/t_page ]; do sleep 0.1; done
sleep $MOTION
python3 $P/shot.py $O/dec "$SHOTS" > $O/shot_dec.log 2>&1
while [ ! -e $O/server.done ]; do sleep 0.2; done
touch $O/client.done
kill -- -\$CP 2>/dev/null; sleep 1; kill \$SP 2>/dev/null; wait 2>/dev/null
EOF
chmod +x $O/server.sh $O/client.sh
( sleep $((MOTION + 75)); touch $O/abort ) & WD=$!
timeout $((MOTION + 90)) dbus-run-session -- $O/client.sh 2>/dev/null &
timeout $((MOTION + 90)) dbus-run-session -- $O/server.sh 2>/dev/null
wait %2 2>/dev/null; kill $WD 2>/dev/null
rm -rf $O/prof; rm -f /run/user/1000/gnome-shell-disable-extensions /run/user/1000/wayland-pix*
echo "== $L  ($RES, ${GFX:-/gfx:AVC444:on}, helper=${HELPER:+yes})"
grep -hoE 'Got GFX RDPGFX_CODECID_[A-Z0-9_v]+' $O/client.log | sort | uniq -c | tr '\n' ' '; echo
grep -hE 'AVC encode session closed|encode latency|Hardware AVC helper' $O/grd.log | sed 's/^.*\[RDP\] //' | cut -c1-200
i=0; for t in ${SHOTS//,/ }; do
  if [ -s $O/src-$i.png ] && [ -s $O/dec-$i.png ]; then echo "-- ${t}s after motion stopped"; python3 $P/compare.py $O/src-$i.png $O/dec-$i.png $O/crop$i; else echo "-- shot $i missing"; cat $O/shot_src.log $O/shot_dec.log 2>/dev/null | tail -4; fi
  i=$((i+1)); done
