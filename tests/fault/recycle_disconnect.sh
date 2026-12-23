#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# recycle_disconnect.sh <daemon pid> <out dir>: F9b. From t_page+2 s on, as soon as the test daemon has two helper
# children (= pending helper of a recycle exists), kill the test client (sdl-freerdp connected to port 3391, process
# group of the client started by this run's client.sh). client.sh RECONNECT then starts a new client.
GP=$1; O=$2
python3 -c "import time; time.sleep(max(0, float(open('$O/t_page').read()) + 2 - time.time()))"
while kill -0 $GP 2>/dev/null; do
  hs=$(pgrep -P $GP | tr '\n' ' '); n=$(echo $hs | wc -w)
  if [ $n -ge 2 ]; then
    c=$(pgrep -x sdl-freerdp | while read p; do tr '\0' ' ' < /proc/$p/cmdline | grep -q '127.0.0.1:3391' && echo $p; done | head -1)
    kill $c; echo "$(date +%s.%N) DISCONNECT client $c while helpers: $hs" >> $O/faults; break
  fi
  sleep 0.005
done
