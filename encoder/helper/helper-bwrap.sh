#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Production wrapper for GRD_AVC_HW_HELPER on this GPU-PV guest: runs grd-vaenc-next with AMD_SO_DIR
# bind-mounted OVER the D3D12 driver-store directory, using bubblewrap (allowed for unprivileged users by
# Ubuntu's stock bwrap-userns-restrict AppArmor profile; plain `unshare -Urm` is not, under the systemd
# user manager). The mount hides the original directory, so AMD_SO_DIR must contain BOTH amdxc64.so (the
# D3D12 user-mode driver) and libamdenc64.so. If AMD_SO_DIR is the driver-store directory itself (the
# encoder library was placed there), no bind mount is made.
# Configuration (not shipped): helper-ns.conf next to this script, or the file named by HELPER_NS_CONF:
#   AMD_SO_DIR=<directory holding amdxc64.so and libamdenc64.so>
#   DRIVER_STORE_DIR=<driver-store directory of the d3d12 user-mode driver>
# NEXT_HELPER_BIN overrides the helper binary (tests).
# bwrap stays the parent of the helper and grd kills the bwrap process. bwrap's --die-with-parent alone
# does not kill a stopped helper (its PR_SET_PDEATHSIG is lost with bwrap's credential change; measured),
# so the helper sets PR_SET_PDEATHSIG=SIGKILL itself (GRD_VAENC_DIE_WITH_PARENT=1). fds 3 (socket) and 4
# (memfd) are inherited unchanged (bwrap does not close fds).
d=$(dirname "$(readlink -f "$0")")
conf=${HELPER_NS_CONF:-$d/helper-ns.conf}
[ -r "$conf" ] || { echo "helper-bwrap.sh: $conf missing" >&2; exit 126; }
. "$conf"
for so in amdxc64.so libamdenc64.so; do
  [ -f "$AMD_SO_DIR/$so" ] || { echo "helper-bwrap.sh: AMD_SO_DIR=$AMD_SO_DIR lacks $so (it must contain both amdxc64.so and libamdenc64.so)" >&2; exit 126; }
done
export GRD_VAENC_DIE_WITH_PARENT=1
if [ "$(readlink -f "$AMD_SO_DIR")" = "$(readlink -f "$DRIVER_STORE_DIR")" ]; then
  exec bwrap --dev-bind / / --die-with-parent -- "${NEXT_HELPER_BIN:-$d/grd-vaenc-next}" "$@"
fi
exec bwrap --dev-bind / / --bind "$AMD_SO_DIR" "$DRIVER_STORE_DIR" --die-with-parent -- \
  "${NEXT_HELPER_BIN:-$d/grd-vaenc-next}" "$@"
