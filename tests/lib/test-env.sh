# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 tuolaji996 and contributors
#
# Common environment and production-refusal guard for the RDP test harnesses (sourced, never executed).
# Every harness that starts a test gnome-remote-desktop daemon or an RDP client sources this file first.
#
# Required:
#   GPUPV_WORK              work tree with the builds and the output directories. The harnesses expect the
#                           reference layout under it: build/grd-next (patched daemon build), helper-next
#                           (helper build + wrappers + helper-ns.conf), prefix-freerdp (FreeRDP 3 client with
#                           sdl-freerdp), results/ (outputs).
#   RDP_TEST_PASSWORD_FILE  file holding the password of the TEST RDP account (never the production one)
#   GRD_TEST_DATA_DIR       XDG_DATA_HOME of the isolated test daemon (its gnome-remote-desktop/ holds the test
#                           credentials and the test TLS certificate). Must not be your real data dir.
# Optional:
#   RDP_TEST_USER           test RDP user name (default: gputest)
#   GPUPV_TEST_PORT         port of the isolated test daemon (default: 3391). 3389 is always refused.
# The harnesses never talk to gnome-remote-desktop-headless.service or port 3389; this guard makes a
# misconfiguration fail closed instead of falling through to production values.

TESTS_DIR=${TESTS_DIR:-$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)}   # callers live in tests/<group>/ (others preset TESTS_DIR)
gpupv_test_die() { echo "test guard: $*: refusing to run" >&2; exit 97; }

: "${GPUPV_WORK:?set GPUPV_WORK (see tests/README.md)}"
: "${RDP_TEST_PASSWORD_FILE:?set RDP_TEST_PASSWORD_FILE (password file of the TEST RDP account)}"
: "${GRD_TEST_DATA_DIR:?set GRD_TEST_DATA_DIR (XDG_DATA_HOME of the isolated test daemon)}"
RDP_TEST_USER=${RDP_TEST_USER:-gputest}
GPUPV_TEST_PORT=${GPUPV_TEST_PORT:-3391}

gpupv_test_port_guard() {  # gpupv_test_port_guard <port>
  case ${1:-} in
    ''|*[!0-9]*) gpupv_test_die "port '${1:-}' is not a number" ;;
    3389) gpupv_test_die "port 3389 is the production RDP port" ;;
  esac
}
gpupv_test_port_guard "$GPUPV_TEST_PORT"
[ -r "$RDP_TEST_PASSWORD_FILE" ] || gpupv_test_die "RDP_TEST_PASSWORD_FILE $RDP_TEST_PASSWORD_FILE is not readable"
[ -d "$GRD_TEST_DATA_DIR" ] || gpupv_test_die "GRD_TEST_DATA_DIR $GRD_TEST_DATA_DIR is not a directory"
_gpupv_real_data=$(readlink -f "${XDG_DATA_HOME:-$HOME/.local/share}")
[ "$(readlink -f "$GRD_TEST_DATA_DIR")" != "$_gpupv_real_data" ] || \
  gpupv_test_die "GRD_TEST_DATA_DIR is your real data dir (production credentials)"
case $(readlink -f "$RDP_TEST_PASSWORD_FILE") in
  "$_gpupv_real_data"/gnome-remote-desktop/*) gpupv_test_die "RDP_TEST_PASSWORD_FILE lies in the production grd data dir" ;;
esac
unset _gpupv_real_data
export TESTS_DIR GPUPV_WORK RDP_TEST_PASSWORD_FILE GRD_TEST_DATA_DIR RDP_TEST_USER GPUPV_TEST_PORT
