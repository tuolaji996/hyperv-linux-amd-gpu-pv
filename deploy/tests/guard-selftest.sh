#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 tuolaji996 and contributors
#
# guard-selftest.sh [work dir]: negative tests for the GPUPV_REQUIRE_TEST guard in deploy/gpupv-ctl.
# Never touches any unit: systemctl, journalctl, systemd-run, ss and flock are replaced by stubs (first in
# PATH) that only record that they were called and fail. gpupv-ctl is run with `status`; the guard must refuse
# (exit 1) before any of the stubs is reached. HOME is a fake home under the work dir. Takes ~1 s.
set -u
K=$(dirname "$(readlink -f "$0")")
CTL=$(readlink -f "$K/../gpupv-ctl")
W=${1:-$(mktemp -d "${TMPDIR:-/tmp}/gpguard.XXXX")}
mkdir -p "$W/stubs" "$W/fakehome" "$W/t"
CALLS=$W/stub-calls.log; : > "$CALLS"
for c in systemctl journalctl systemd-run ss flock python3; do
  printf '#!/bin/sh\necho "%s $*" >> "%s"\nexit 97\n' "$c" "$CALLS" > "$W/stubs/$c"; chmod +x "$W/stubs/$c"
done
REALHOME=$(getent passwd "$(id -un)" | cut -d: -f6)
pass=0 fail=0

# A complete, valid test target (all values point into $W)
valid=(GPUPV_UNIT=gpupv-test-grd.service GPUPV_PORT=3393
       GPUPV_DROPIN_DIR="$W/fakehome/.config/systemd/user/gpupv-test-grd.service.d"
       GPUPV_CONF_DIR="$W/t/conf" GPUPV_LIB_DIR="$W/t/lib" GPUPV_STATE_DIR="$W/t/state"
       GPUPV_ROLLBACK_UNIT=gpupv-test-auto-rollback.service)

run() {  # run <name> <expected rc> <cmd> [VAR=value | -VAR (drop) ...]
  local name=$1 want=$2 cmd=$3; shift 3
  local command=("$cmd")
  if [ "${1:-}" = --arg ]; then command+=("$2"); shift 2; fi
  local env=("${valid[@]}") a i rc before out=$W/out.$((pass + fail))
  for a in "$@"; do
    case $a in
      -*) for i in "${!env[@]}"; do [ "${env[$i]%%=*}" = "${a#-}" ] && unset 'env[i]'; done ;;
      *)  for i in "${!env[@]}"; do [ "${env[$i]%%=*}" = "${a%%=*}" ] && unset 'env[i]'; done; env+=("$a") ;;
    esac
  done
  before=$(wc -l < "$CALLS")
  env -i PATH="$W/stubs:/usr/bin:/bin" HOME="$W/fakehome" NO_COLOR=1 GPUPV_REQUIRE_TEST=1 "${env[@]}" \
    "$CTL" "${command[@]}" > "$out" 2>&1
  rc=$?
  if [ "$rc" = "$want" ] && { [ "$want" = 0 ] || [ "$(wc -l < "$CALLS")" = "$before" ]; }; then
    pass=$((pass + 1)); echo "PASS  $name (rc=$rc)"
  else
    fail=$((fail + 1)); echo "FAIL  $name (rc=$rc, want $want; stub calls: $(( $(wc -l < "$CALLS") - before )))"
    sed 's/^/      /' "$out"
  fi
}

run "complete test target, help"                0 help
run "unit unset (live default)"                 1 status -GPUPV_UNIT
run "unit = live unit"                          1 status GPUPV_UNIT=gnome-remote-desktop-headless.service
run "port unset (3389)"                         1 status -GPUPV_PORT
run "port with leading zero"                    1 status GPUPV_PORT=03389
run "probe positional production port"          1 probe --arg 3389
run "port-check positional production port"     1 port-check --arg 3389
run "drop-in dir of a non-test unit"           1 status GPUPV_DROPIN_DIR="$W/fakehome/.config/systemd/user/foo.service.d"
run "drop-in dir = live drop-in (fake HOME)"    1 status GPUPV_DROPIN_DIR="$W/fakehome/.config/systemd/user/gnome-remote-desktop-headless.service.d"
run "drop-in dir = live drop-in (real home)"    1 status GPUPV_DROPIN_DIR="$REALHOME/.config/systemd/user/gnome-remote-desktop-headless.service.d"
run "conf dir unset"                            1 status -GPUPV_CONF_DIR
run "conf dir = real ~/.config/gpupv"           1 status GPUPV_CONF_DIR="$REALHOME/.config/gpupv"
run "conf dir under real ~/.config/gpupv"       1 status GPUPV_CONF_DIR="$REALHOME/.config/gpupv/x/.."
run "lib dir unset"                             1 status -GPUPV_LIB_DIR
run "lib dir = real ~/.local/lib/gpupv"         1 status GPUPV_LIB_DIR="$REALHOME/.local/lib/gpupv"
run "state dir unset"                           1 status -GPUPV_STATE_DIR
run "state dir = real ~/.local/state/gpupv"     1 status GPUPV_STATE_DIR="$REALHOME/.local/state/gpupv/"
run "rollback unit unset (live)"                1 status -GPUPV_ROLLBACK_UNIT
run "rollback unit not gpupv-test-*"            1 status GPUPV_ROLLBACK_UNIT=foo.service
echo "guard-selftest: $pass passed, $fail failed (work dir $W)"
[ "$fail" -eq 0 ]
