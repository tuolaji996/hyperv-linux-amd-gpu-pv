#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Wrapper for GRD_AVC_HW_HELPER on this GPU-PV guest: runs grd-vaenc-next in a private user+mount
# namespace in which AMD_SO_DIR is bind-mounted OVER the D3D12 driver-store directory, so AMD_SO_DIR must
# contain BOTH amdxc64.so and libamdenc64.so. If AMD_SO_DIR is the driver-store directory itself, the helper
# is exec()ed directly, without a namespace. It exec()s all the way down, so the process grd spawns (and
# kills) is the helper itself.
# Configuration (not shipped): helper-ns.conf next to this script, or the file named by HELPER_NS_CONF:
#   AMD_SO_DIR=<directory holding amdxc64.so and libamdenc64.so>
#   DRIVER_STORE_DIR=<driver-store directory of the d3d12 user-mode driver>
# NEXT_HELPER_BIN overrides the helper binary (tests).
d=$(dirname "$(readlink -f "$0")")
conf=${HELPER_NS_CONF:-$d/helper-ns.conf}
[ -r "$conf" ] || { echo "helper-ns.sh: $conf missing" >&2; exit 126; }
. "$conf"
HELPER_BIN=${NEXT_HELPER_BIN:-$d/grd-vaenc-next}
for so in amdxc64.so libamdenc64.so; do
  [ -f "$AMD_SO_DIR/$so" ] || { echo "helper-ns.sh: AMD_SO_DIR=$AMD_SO_DIR lacks $so (it must contain both amdxc64.so and libamdenc64.so)" >&2; exit 126; }
done
[ "$(readlink -f "$AMD_SO_DIR")" = "$(readlink -f "$DRIVER_STORE_DIR")" ] && exec "$HELPER_BIN" "$@"
export AMD_SO_DIR DRIVER_STORE_DIR HELPER_BIN
exec unshare -Urm sh -c 'mount --bind "$AMD_SO_DIR" "$DRIVER_STORE_DIR" && exec "$HELPER_BIN" "$@"' sh "$@"
