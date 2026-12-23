#!/bin/sh
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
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

[ -n "${GPUPV_WORK:-}" ] || gpupv_test_die 'set GPUPV_WORK (see tests/README.md)'
[ -n "${RDP_TEST_PASSWORD_FILE:-}" ] || gpupv_test_die 'set RDP_TEST_PASSWORD_FILE (test account password file)'
[ -n "${GRD_TEST_DATA_DIR:-}" ] || gpupv_test_die 'set GRD_TEST_DATA_DIR (isolated test data directory)'
RDP_TEST_USER=${RDP_TEST_USER:-gputest}
GPUPV_TEST_PORT=${GPUPV_TEST_PORT:-3391}

gpupv_test_port_guard() {  # gpupv_test_port_guard <port>
  case ${1:-} in
    ''|*[!0-9]*) gpupv_test_die "port '${1:-}' is not a number" ;;
    0*|??????*) gpupv_test_die "port '$1' must use canonical decimal notation (1–65535)" ;;
  esac
  [ "$1" -le 65535 ] || gpupv_test_die "port '$1' is out of range"
  [ "$1" != 3389 ] || gpupv_test_die 'port 3389 is the production RDP port'
}
gpupv_test_port_guard "$GPUPV_TEST_PORT"
[ -f "$RDP_TEST_PASSWORD_FILE" ] && [ -r "$RDP_TEST_PASSWORD_FILE" ] || gpupv_test_die "RDP_TEST_PASSWORD_FILE $RDP_TEST_PASSWORD_FILE is not a readable regular file"
[ -d "$GRD_TEST_DATA_DIR" ] || gpupv_test_die "GRD_TEST_DATA_DIR $GRD_TEST_DATA_DIR is not a directory"
_gpupv_test_data=$(realpath -e -- "$GRD_TEST_DATA_DIR") || gpupv_test_die 'cannot resolve test data directory'
_gpupv_test_grd=$(realpath -m -- "$GRD_TEST_DATA_DIR/gnome-remote-desktop") || gpupv_test_die 'cannot resolve test GRD data directory'
_gpupv_password=$(realpath -e -- "$RDP_TEST_PASSWORD_FILE") || gpupv_test_die 'cannot resolve test password file'
_gpupv_passwd_home=$(getent passwd "$(id -u)" | cut -d: -f6)
for _gpupv_candidate in "${XDG_DATA_HOME:-$HOME/.local/share}" "$HOME/.local/share" "${_gpupv_passwd_home:-$HOME}/.local/share"; do
  _gpupv_real_data=$(realpath -m -- "$_gpupv_candidate") || gpupv_test_die 'cannot resolve production data directory'
  [ "$_gpupv_test_data" != "$_gpupv_real_data" ] || gpupv_test_die 'GRD_TEST_DATA_DIR is your real data dir (production credentials)'
  _gpupv_real_grd=$(realpath -m -- "$_gpupv_candidate/gnome-remote-desktop") || gpupv_test_die 'cannot resolve production GRD data directory'
  case $_gpupv_test_data/ in
    "$_gpupv_real_grd"/*) gpupv_test_die 'test data directory points into production credentials' ;;
  esac
  case $_gpupv_test_grd/ in
    "$_gpupv_real_grd"/*) gpupv_test_die 'test GRD data directory points into production credentials' ;;
  esac
  case $_gpupv_password in
    "$_gpupv_real_grd"/*) gpupv_test_die 'RDP_TEST_PASSWORD_FILE lies in the production GRD data directory' ;;
  esac
done
unset _gpupv_test_data _gpupv_test_grd _gpupv_password _gpupv_passwd_home _gpupv_candidate _gpupv_real_data _gpupv_real_grd
export TESTS_DIR GPUPV_WORK RDP_TEST_PASSWORD_FILE GRD_TEST_DATA_DIR RDP_TEST_USER GPUPV_TEST_PORT
