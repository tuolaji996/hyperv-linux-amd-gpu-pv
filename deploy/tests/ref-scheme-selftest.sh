#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Run against the active mock service after loading setup-test-env.sh's env-mock.
set -euo pipefail
state=${1:?path to the mock state}
if [[ ${GPUPV_REQUIRE_TEST:-} != 1 || ${GPUPV_UNIT:-} != gpupv-test-grd.service ||
      ${GPUPV_CONF_DIR:-} != "$state/conf" || ! -f $state/behaviour ]]; then
  echo 'Load the isolated mock deployment environment before running this test' >&2
  exit 97
fi
here=$(realpath "$(dirname "$0")")
ctl=$here/../gpupv-ctl
conf=$state/conf/encoder.conf

"$ctl" avc444 --ref-scheme 0
grep -qx 'GRD_AVC_HW_REF_SCHEME=0' "$conf"
status=$("$ctl" status)
grep -Eq '^Running scheme: +0 ' <<< "$status"
pid=$(systemctl --user show "$GPUPV_UNIT" -p MainPID --value)
"$ctl" avc444 --ref-scheme 0
[[ $(systemctl --user show "$GPUPV_UNIT" -p MainPID --value) == "$pid" ]]

expect_invalid() {
  local rc=0
  "$ctl" "$@" || rc=$?
  [[ $rc == 1 ]]
  grep -qx 'GRD_AVC_HW_REF_SCHEME=0' "$conf"
  [[ $(systemctl --user show "$GPUPV_UNIT" -p MainPID --value) == "$pid" ]]
}
expect_invalid avc444 --ref-scheme 1
expect_invalid avc444 --ref-scheme
expect_invalid avc444 --ref-scheme 0 --ref-scheme 2
expect_invalid avc420 --ref-scheme 0

saved_behaviour=$(cat "$state/behaviour")
trap 'printf "%s\n" "$saved_behaviour" > "$state/behaviour"' EXIT
printf '%s\n' 'avc444/2:exit' > "$state/behaviour"
rc=0
"$ctl" avc444 --ref-scheme 2 || rc=$?
[[ $rc == 5 ]]
grep -qx 'GRD_AVC_HW_REF_SCHEME=0' "$conf"
status=$("$ctl" status)
grep -Eq '^Running scheme: +0 ' <<< "$status"

printf '%s\n' healthy > "$state/behaviour"
"$ctl" avc444
grep -qx 'GRD_AVC_HW_REF_SCHEME=2' "$conf"
echo 'Reference scheme selection, no-op, invalid input, and restoration passed'
