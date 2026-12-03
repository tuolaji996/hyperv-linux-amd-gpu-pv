#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# run-suite.sh [state dir]: sets up the gpupv-test-* units, runs every scenario against them (never the live
# unit), writes tests/transcripts/*.txt, tears everything down. Port 3393 must be free. ~6-8 minutes.
# Uses the kit's own gpupv-ctl (deploy/gpupv-ctl); ~/.local/bin/gpupv-ctl and the live unit are never used.
set -u
# Inputs (required): GPUPV_TEST_BUILD = meson build dir of the patched daemon, GPUPV_TEST_HELPER = helper dir
# (grd-vaenc-next, wrappers, helper-ns.conf). Optional: GPUPV_TEST_AMD_SO_DIR (see setup-test-env.sh).
: "${GPUPV_TEST_BUILD:?set GPUPV_TEST_BUILD}" "${GPUPV_TEST_HELPER:?set GPUPV_TEST_HELPER}"
export GPUPV_TEST_BUILD GPUPV_TEST_HELPER
# Safety: from here on gpupv-ctl refuses to touch any unit that is not gpupv-test-* (see gpupv-ctl main()).
export GPUPV_REQUIRE_TEST=1
K=$(dirname "$(readlink -f "$0")")
T=${1:-$(mktemp -d "${TMPDIR:-/tmp}/gpsuite.XXXX")}
TR=$K/transcripts; mkdir -p "$TR"; rm -f "$TR"/*.txt
# The kit copy, NOT ~/.local/bin/gpupv-ctl (the live drop-in calls that one; the suite never touches it).
# Test drop-ins and the test rollback unit reference this path (gpupv-ctl writes its own path).
CTL=$(readlink -f "$K/../gpupv-ctl")
LIVE_PID0=$(systemctl --user show -p MainPID --value gnome-remote-desktop-headless.service)   # read-only
if ss -Hltn 'sport = :3393' | grep -q .; then echo "port 3393 busy" >&2; exit 1; fi
LIVE_DROPIN_DIR=$HOME/.config/systemd/user/gnome-remote-desktop-headless.service.d
# Second, independent guard (in addition to GPUPV_REQUIRE_TEST in gpupv-ctl): checked before EVERY gpupv-ctl
# invocation of this suite. A failed `source` of the test env can never fall through to the live defaults.
assert_test_target() {
  case ${GPUPV_UNIT:-} in gpupv-test-*) ;; *) echo "SUITE GUARD: GPUPV_UNIT='${GPUPV_UNIT:-}' is not gpupv-test-*: ABORT" >&2; kill -TERM $$; exit 99 ;; esac
  case ${GPUPV_PORT:-} in ''|3389) echo "SUITE GUARD: GPUPV_PORT='${GPUPV_PORT:-}' (unset or live 3389): ABORT" >&2; kill -TERM $$; exit 99 ;; esac
  case ${GPUPV_DROPIN_DIR:-} in ''|"$LIVE_DROPIN_DIR"|"$LIVE_DROPIN_DIR"/) echo "SUITE GUARD: GPUPV_DROPIN_DIR='${GPUPV_DROPIN_DIR:-}' (unset or live): ABORT" >&2; kill -TERM $$; exit 99 ;; esac
  [ "${GPUPV_REQUIRE_TEST:-}" = 1 ] || { echo "SUITE GUARD: GPUPV_REQUIRE_TEST not 1: ABORT" >&2; kill -TERM $$; exit 99; }
  case ${GPUPV_ROLLBACK_UNIT:-} in gpupv-test-*) ;; *) echo "SUITE GUARD: GPUPV_ROLLBACK_UNIT='${GPUPV_ROLLBACK_UNIT:-}' is not gpupv-test-*: ABORT" >&2; kill -TERM $$; exit 99 ;; esac
  local v name live p
  for v in GPUPV_CONF_DIR:.config/gpupv GPUPV_LIB_DIR:.local/lib/gpupv GPUPV_STATE_DIR:.local/state/gpupv; do
    name=${v%%:*}; live=$(realpath -m "$HOME/${v#*:}"); p=${!name:-}
    [ -n "$p" ] || { echo "SUITE GUARD: $name unset (would be the live ~/${v#*:}): ABORT" >&2; kill -TERM $$; exit 99; }
    p=$(realpath -m "$p")
    case $p/ in "$live"/*) echo "SUITE GUARD: $name='$p' is (under) the live ~/${v#*:}: ABORT" >&2; kill -TERM $$; exit 99 ;; esac
  done
}
gpupv-ctl() { assert_test_target; "$CTL" "$@"; }
san() { sed -e "s#$T#\$T#g" -e "s#$HOME#~#g"; }
U=gpupv-test-grd.service; DD=$HOME/.config/systemd/user/$U.d
mainpid() { local p; p=$(systemctl --user show -p MainPID --value "$1"); [ "${p:-0}" -gt 1 ] && echo "$p" || echo none; }   # never 0: kill 0 = own process group
wait_stock() { local i; for i in $(seq 120); do sleep 1; [ ! -e "$DD/60-gpupv.conf" ] && [ "$(systemctl --user show -p ActiveState --value $U)" = active ] && break; done; sleep 1; echo "stock running after ${i}s"; }
jr() { journalctl --user -u $U -u gpupv-test-auto-rollback.service --since "@$1" --no-pager -o short-iso | cut -c27- | grep -vE 'PyGIDeprecation|unix_signal_add'; }
client() { python3 -c 'import socket,time,sys; s=socket.create_connection(("127.0.0.1",3393)); s.sendall(b"GPUPV-SESSION"); time.sleep(float(sys.argv[1]))' "$1" & CP=$!; }

"$K/setup-test-env.sh" "$T" > "$TR/00-setup.txt" 2>&1 || { echo "test setup FAILED, aborting (see $TR/00-setup.txt)" >&2; exit 1; }
source "$T/env-mock" || exit 1
assert_test_target
echo "resolved target: unit=$GPUPV_UNIT port=$GPUPV_PORT dropin_dir=$GPUPV_DROPIN_DIR require_test=$GPUPV_REQUIRE_TEST" | tee "$TR/00-target.txt"
case ${GPUPV_UNIT:-} in gpupv-test-*) ;; *) echo "GPUPV_UNIT not a test unit after setup: aborting" >&2; exit 1 ;; esac
systemctl --user start $U; sleep 1

{ echo '### helper-ns.sh alone would fail under systemd --user; mock wrappers: helper-bwrap.sh (real bwrap) + helper-ns.sh'
  echo '$ gpupv-ctl status'; gpupv-ctl status
  echo; echo '$ gpupv-ctl avc444'; gpupv-ctl avc444; echo "rc=$?"
  echo; echo '$ gpupv-ctl status'; gpupv-ctl status
  echo; echo '$ ls drop-in dir; cat 60-gpupv.conf encoder.conf'; ls "$DD"; cat "$DD/60-gpupv.conf" "$T/conf/encoder.conf"
  echo; echo '$ daemon env per start (journal)'; journalctl --user -u $U --since -1min --no-pager -o cat | grep -E 'mock-grd: role|preflight|port-check'
} 2>&1 | san > "$TR/01-stock-to-avc444-bwrap.txt"

{ echo '$ gpupv-ctl avc444   # same config again'; gpupv-ctl avc444; echo "rc=$?"
  echo; echo '$ gpupv-ctl avc420'; gpupv-ctl avc420 | tail -3; echo "rc=${PIPESTATUS[0]}"
  echo; echo '$ gpupv-ctl software'; gpupv-ctl software | tail -3; echo "rc=${PIPESTATUS[0]}"
  echo; echo '$ gpupv-ctl status'; gpupv-ctl status
  echo; echo '$ gpupv-ctl software   # idempotent'; gpupv-ctl software | tail -2; echo "rc=${PIPESTATUS[0]}"
  echo; echo '$ gpupv-ctl software --force'; gpupv-ctl software --force | tail -1; echo "rc=${PIPESTATUS[0]}"
  echo; echo '### helper-bwrap.sh broken -> falls back to helper-ns.sh (it passes its service-context test)'
  touch "$T/bwrap-broken"; echo '$ gpupv-ctl avc444'; gpupv-ctl avc444 | grep -E 'wrapper|Switched'; echo "rc=${PIPESTATUS[0]}"; grep -E 'WRAPPER|HELPER=' "$T/conf/encoder.conf"
  rm -f "$T/bwrap-broken"; echo '$ gpupv-ctl avc444   (bwrap fixed: wrapper changes -> config differs -> restart)'; gpupv-ctl avc444 | grep -E 'wrapper|Switched|Already'
  echo; echo '$ daemon env per start'; journalctl --user -u $U --since -2min --no-pager -o cat | grep 'mock-grd: role'
} 2>&1 | san > "$TR/02-modes-idempotency-wrapper-choice.txt"

"$K/ref-scheme-selftest.sh" "$T" 2>&1 | san > "$TR/02b-reference-scheme.txt"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
  echo "Reference scheme test failed. See $TR/02b-reference-scheme.txt" >&2
  "$K/setup-test-env.sh" --teardown "$T"
  exit 1
fi

{ echo '# simulated client session: daemon spawns the helper through helper-bwrap.sh (daemon -> bwrap -> grd-vaenc-next)'
  client 30; sleep 2
  dp=$(mainpid $U); echo "\$ ps --forest below the daemon ($dp)"; ps -o pid,ppid,comm --forest -g "$(ps -o sid= -p "$dp" | tr -d ' ')" | grep -E "bwrap|grd-vaenc|python|PID"
  echo '$ gpupv-ctl status'; gpupv-ctl status; kill $CP; wait $CP 2>/dev/null; sleep 1
  echo; echo '# helper failure injected'; touch "$T/helper-fail"; client 30; sleep 2
  echo '$ gpupv-ctl status'; gpupv-ctl status; kill $CP; wait $CP 2>/dev/null; rm -f "$T/helper-fail"; sleep 1
  echo; echo '$ gpupv-ctl logs -n 8'; gpupv-ctl logs -n 8
} 2>&1 | san > "$TR/03-status-encoder-in-use.txt"

{ echo '### avc420 crashes 3 s after start; previous avc444 must be restored'
  echo 'avc420:crash3' > "$T/behaviour"; echo '$ gpupv-ctl avc420'; gpupv-ctl avc420; echo "rc=$?"; sleep 3
  echo '$ auto-rollback unit journal'; journalctl --user -u gpupv-test-auto-rollback.service --since -1min --no-pager -o cat
  echo; echo '### avc444 broken, previous stock'; gpupv-ctl rollback >/dev/null; echo 'avc444:exit' > "$T/behaviour"
  echo '$ gpupv-ctl avc444'; gpupv-ctl avc444 | grep -E 'FAIL|!!!|restored|stock daemon running'; echo "rc=${PIPESTATUS[0]}"
  echo; echo '### concurrent switch'; echo healthy > "$T/behaviour"
  # let the auto-rollback unit fired by the failed switch above finish and release the lock first
  for i in $(seq 60); do systemctl --user is-active -q gpupv-test-auto-rollback.service || flock -n "$T/state/switch.lock" true && break; sleep 1; done
  gpupv-ctl avc444 > "$T/first.out" 2>&1 & FP=$!; sleep 1.5
  echo '$ gpupv-ctl software   (while gpupv-ctl avc444 runs)'; gpupv-ctl software; echo "rc=$?"; wait $FP; echo "first rc=$?"; tail -1 "$T/first.out"
} 2>&1 | san > "$TR/04-failed-switch-restore-concurrency.txt"

{ echo '### A. isolated crash (SIGKILL once): restarted, no rollback (RestartMode=direct)'
  T0=$(date +%s); kill -KILL "$(mainpid $U)"; sleep 5; jr "$T0" | grep systemd; gpupv-ctl status | sed -n 2,4p
  for b in crash3 hang-nolisten nobus exit; do
    echo; echo "### B. crash loop, behaviour avc444:$b after a SIGKILL"
    echo healthy > "$T/behaviour"; gpupv-ctl avc444 >/dev/null 2>&1 || echo "switch failed"
    echo "avc444:$b" > "$T/behaviour"; T0=$(date +%s); kill -KILL "$(mainpid $U)"; wait_stock
    jr "$T0" | grep -E 'port-check|timed out|Failed with|Scheduled restart|repeated too quickly|OnFailure|stock daemon active'
    echo "drop-ins: $(ls "$DD" | tr '\n' ' ')"
  done
  echo; echo '### C. gpupv-ctl test-rollback'; echo healthy > "$T/behaviour"; gpupv-ctl avc444 >/dev/null
  echo '$ gpupv-ctl test-rollback'; gpupv-ctl test-rollback; echo "rc=$?"
  echo '$ gpupv-ctl status | grep -E "Configured|auto-rollback"'; gpupv-ctl status | grep -E 'Configured|auto-rollback'
} 2>&1 | san > "$TR/05-crash-loops-auto-rollback.txt"

{ echo healthy > "$T/behaviour"
  echo '### 1. manual rollback with the snapshot dir deleted'; gpupv-ctl software | tail -1
  cp -a "$T/lib" "$T/lib.bak"; rm -rf "$T/lib"; echo '$ gpupv-ctl rollback'; gpupv-ctl rollback; echo "rc=$?"; rm -rf "$T/lib"; mv "$T/lib.bak" "$T/lib"
  echo; echo '### 2. snapshot deleted, unit restarted (as at boot) -> 203/EXEC loop -> auto-rollback'
  gpupv-ctl avc444 | tail -1; cp -a "$T/lib" "$T/lib.bak"; rm -rf "$T/lib"; T0=$(date +%s); systemctl --user restart $U 2>&1 | head -1; wait_stock
  jr "$T0" | grep -E '203|repeated|OnFailure|stock daemon active'; rm -rf "$T/lib"; mv "$T/lib.bak" "$T/lib"
  echo; echo '### 3. gpupv-ctl missing + crash loop -> inline fallback'
  gpupv-ctl avc444 | tail -1; mv "$CTL" "$CTL.away"; echo 'avc444:exit' > "$T/behaviour"; T0=$(date +%s); kill -KILL "$(mainpid $U)"; wait_stock
  mv "$CTL.away" "$CTL"; echo healthy > "$T/behaviour"; jr "$T0" | grep -E 'repeated|OnFailure|inline|role=stock'
  echo; echo '### 4. manual rollback during an active crash loop'
  GPUPV_START_LIMIT_BURST=10 gpupv-ctl avc444 | tail -1; echo 'avc444:exit' > "$T/behaviour"; kill -KILL "$(mainpid $U)"; sleep 4
  echo "state: $(systemctl --user show -p ActiveState -p SubState -p NRestarts --value $U | tr '\n' ' ')"
  echo '$ gpupv-ctl rollback'; gpupv-ctl rollback; echo "rc=$?"; echo healthy > "$T/behaviour"
  echo "drop-ins: $(ls "$DD" | tr '\n' ' ')"
} 2>&1 | san > "$TR/06-rollback-snapshot-deleted-ctl-missing.txt"

{ assert_test_target; E="env -i HOME=$HOME PATH=/usr/bin:/bin $(env | grep '^GPUPV_' | sed 's/^/"/;s/$/"/' | tr '\n' ' ')"
  echo '$ env -i HOME=~ PATH=/usr/bin:/bin [GPUPV_* test vars] gpupv-ctl status'; eval "$E $CTL status"; echo "rc=$?"
  echo '$ ... avc444'; eval "$E $CTL avc444" | tail -1; echo '$ ... rollback'; eval "$E $CTL rollback" | tail -1
  echo '$ env -i ... XDG_RUNTIME_DIR=/nonexistent gpupv-ctl status'; eval "$E XDG_RUNTIME_DIR=/nonexistent $CTL status"; echo "rc=$?"
  assert_test_target; echo; echo "ESC chars: piped $(gpupv-ctl status | tr -cd '\033' | wc -c), TTY $(script -qec "$CTL status" /dev/null | tr -cd '\033' | wc -c), TTY+NO_COLOR $(NO_COLOR=1 script -qec "$CTL status" /dev/null | tr -cd '\033' | wc -c)"
  echo '$ gpupv-ctl frobnicate'; gpupv-ctl frobnicate 2>&1 | head -3; echo "rc=${PIPESTATUS[0]}"
  echo '$ gpupv-ctl avc444 --bogus'; gpupv-ctl avc444 --bogus; echo "rc=$?"
  echo '$ gpupv-ctl -h | head -1'; gpupv-ctl -h | head -1
  echo; echo '### boot window of the ExecStartPost port check (nothing listens on 3394)'
  echo '$ GPUPV_BOOT_WINDOW=1 gpupv-ctl port-check 3394 2      (uptime above the window: short wait)'; S0=$(date +%s); GPUPV_BOOT_WINDOW=1 gpupv-ctl port-check 3394 2; echo "rc=$? after $(( $(date +%s) - S0 ))s"
  echo '$ GPUPV_BOOT_WINDOW=99999999 GPUPV_BOOT_PORT_WAIT=6 gpupv-ctl port-check 3394 2   (simulated: just booted)'; S0=$(date +%s); GPUPV_BOOT_WINDOW=99999999 GPUPV_BOOT_PORT_WAIT=6 gpupv-ctl port-check 3394 2; echo "rc=$? after $(( $(date +%s) - S0 ))s"
} 2>&1 | san > "$TR/07-env-i-output-cli-bootwindow.txt"

systemctl --user stop $U
source "$T/env-real" || exit 1; R=gpupv-test-real.service
assert_test_target
echo "resolved target: unit=$GPUPV_UNIT port=$GPUPV_PORT dropin_dir=$GPUPV_DROPIN_DIR require_test=$GPUPV_REQUIRE_TEST" | tee -a "$TR/00-target.txt"
systemctl --user start $R; sleep 4
{ echo '### REAL stock daemon -> REAL snapshot (made by install.sh from the build dirs incl. the real helper-bwrap.sh), isolated, port 3393'
  echo '$ gpupv-ctl avc444'; gpupv-ctl avc444; echo "rc=$?"
  echo; echo '$ gpupv-ctl status'; gpupv-ctl status
  echo; echo '$ gpupv-ctl software'; gpupv-ctl software | tail -4; echo "rc=${PIPESTATUS[0]}"
  echo; echo '$ gpupv-ctl avc420'; gpupv-ctl avc420 | grep -E 'wrapper|probe|Switched'; echo "rc=${PIPESTATUS[0]}"
  echo; echo '$ journal (real daemon starts)'; journalctl --user -u $R --since -2min --no-pager -o cat | grep -E 'preflight|port-check|RDP server started'
  echo; echo '$ gpupv-ctl rollback'; gpupv-ctl rollback; echo "rc=$?"
} 2>&1 | san > "$TR/08-real-daemons-isolated.txt"
systemctl --user stop $R

{ echo '### install.sh: idempotency, data dir, versions (test lib dir; GRD_DATA_DIR link not touched: GPUPV_DATA_LINK=0)'
  export GPUPV_LIB_DIR=$T/instlib GPUPV_BIN_DIR=$T/bin GPUPV_NO_UNITS=1 GPUPV_DATA_LINK=0
  B=$GPUPV_TEST_BUILD H=$GPUPV_TEST_HELPER
  echo '$ install.sh build helper'; "$K/../install.sh" "$B" "$H"; echo "rc=$?"
  echo '$ install.sh build helper   (again, same inputs)'; "$K/../install.sh" "$B" "$H"; echo "rc=$?"
  echo '$ install.sh --list'; "$K/../install.sh" --list
  echo '$ snapshot tree'; (cd "$T/instlib/current/" && find . -type f | sort)
  echo '$ MANIFEST head'; head -9 "$T/instlib/current/MANIFEST"
  echo '$ install.sh /nonexistent helper'; "$K/../install.sh" /nonexistent "$H"; echo "rc=$?"
  unset GPUPV_LIB_DIR GPUPV_BIN_DIR GPUPV_NO_UNITS GPUPV_DATA_LINK
} 2>&1 | san > "$TR/09-install.txt"

{ m=$T/libreal/current/MANIFEST
  if grep -qx 'grd_data_relocatable=1' "$m"; then
    # the directory that holds both the recorded build tree and the compiled-in data dir
    dev=$(python3 -c 'import os, sys; print(os.path.commonpath(sys.argv[1:]))' \
          "$(sed -n 's/^build_dir=//p' "$m")" "$(sed -n 's/^grd_data_dir=//p' "$m")")
    GPUPV_DEV_DIR=$dev "$K/snapshot-selfcontained.sh" "$T/libreal/current"; echo "rc=$?"
  else
    echo "SKIP: legacy snapshot without grd_data_relocatable=1 (it relies on the compiled-in data link)"
  fi
} 2>&1 | san > "$TR/10-snapshot-selfcontained-datadir.txt"

"$K/setup-test-env.sh" --teardown "$T" 2>&1 | san > "$TR/11-teardown.txt"
for f in "$TR"/*.txt; do printf '%-55s %s\n' "$(basename "$f")" "$(grep -cE 'rc=[1-9]|\[FAIL\]|!!!' "$f") rc!=0/FAIL/!!! lines"; done
LIVE_PID1=$(systemctl --user show -p MainPID --value gnome-remote-desktop-headless.service)   # read-only
echo "live gnome-remote-desktop-headless.service MainPID before suite: $LIVE_PID0, after: $LIVE_PID1 ($([ "$LIVE_PID0" = "$LIVE_PID1" ] && echo unchanged || echo CHANGED))" | tee "$TR/99-live-pid-check.txt"
