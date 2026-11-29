#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 tuolaji996 and contributors
# build-helper.sh: build the hardware AVC helper (grd-vaenc-next) into an output directory that
# deploy/install.sh accepts as its <helper dir>. Thin wrapper around encoder/helper/build.sh.
#
# usage: scripts/build-helper.sh --out DIR [--sysroot DIR] [--conf FILE] | --print-deps
#   --out DIR      output directory (required): grd-vaenc-next, grd-vaenc-next-testing, helper-bwrap.sh, helper-ns.sh
#   --sysroot DIR  extracted -dev packages for <va/va.h> when libva-dev is not installed
#   --conf FILE    copy FILE to DIR/helper-ns.conf (machine-specific AMD_SO_DIR / DRIVER_STORE_DIR;
#                  template: encoder/helper/helper-ns.conf.example). Without it, DIR/helper-ns.conf must be
#                  created before deploy/install.sh is run.
#   --print-deps   print the Ubuntu build dependencies (apt package names) and exit
# Exit status: 0 built, 1 usage error, 2 build failed.
# Machine-readable result: once the arguments are parsed, the last line on stdout is always one of
#   RESULT build-helper status=ok helper_dir=<dir>
#   RESULT build-helper status=fail exit=<code> helper_dir=<dir>
# (helper_dir is absolute and contains no whitespace; --out with whitespace is refused). status=ok also
# when helper-ns.conf is still missing (a note says so); deploy/install.sh needs it.
set -e
ROOT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
OUT="" SR="" CONF=""
while [ $# -gt 0 ]; do
  case $1 in
    --out) OUT=${2:?}; shift 2 ;;
    --sysroot) SR=${2:?}; shift 2 ;;
    --conf) CONF=${2:?}; shift 2 ;;
    --print-deps) echo "build-essential $("$ROOT/encoder/helper/build.sh" --print-deps)"; exit 0 ;;
    -h|--help) sed -n '4,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "build-helper.sh: unknown argument $1" >&2; exit 1 ;;
  esac
done
[ -n "$OUT" ] || { echo "build-helper.sh: --out is required" >&2; exit 1; }
case $OUT in *[[:space:]]*) echo "build-helper.sh: --out must not contain whitespace" >&2; exit 1 ;; esac
OUT_ABS=$OUT
trap 'rc=$?; if [ "$rc" = 0 ]; then echo "RESULT build-helper status=ok helper_dir=$OUT_ABS";
      else echo "RESULT build-helper status=fail exit=$rc helper_dir=$OUT_ABS"; fi' EXIT
mkdir -p "$OUT"
OUT_ABS=$(cd "$OUT" && pwd)
"$ROOT/encoder/helper/build.sh" --out "$OUT" ${SR:+--sysroot "$SR"} || exit 2
if [ -n "$CONF" ]; then
  grep -q '^AMD_SO_DIR=' "$CONF" && grep -q '^DRIVER_STORE_DIR=' "$CONF" || \
    { echo "build-helper.sh: $CONF lacks AMD_SO_DIR / DRIVER_STORE_DIR" >&2; exit 1; }
  install -m 644 "$CONF" "$OUT/helper-ns.conf"
fi
[ -r "$OUT/helper-ns.conf" ] || echo "build-helper.sh: note: create $OUT/helper-ns.conf before deploy/install.sh"
echo "helper dir (for deploy/install.sh): $OUT_ABS"
