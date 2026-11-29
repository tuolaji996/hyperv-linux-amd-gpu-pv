#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Runs a command in the AMD-encoder namespace (see ../helper-ns.sh for the configuration file).
d=$(dirname "$(readlink -f "$0")")
. "${HELPER_NS_CONF:-$d/../helper-ns.conf}" || exit 126
export LIBVA_DRIVER_NAME=d3d12 GALLIUM_DRIVER=d3d12 D3D12_VIDEO_ENC_ASYNC_DEPTH=1 AMD_SO_DIR DRIVER_STORE_DIR
exec unshare -Urm sh -c 'mount --bind "$AMD_SO_DIR" "$DRIVER_STORE_DIR" && exec "$@"' sh "$@"
