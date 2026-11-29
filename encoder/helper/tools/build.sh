#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Builds the test tools (vaenc-seq, vaenc-check) against the helper's encoder core.
# Environment:
#   GRD_SRC   (required) src/ directory of the patched gnome-remote-desktop tree (for grd-avc-sw-utils.c)
#   SYSROOT   (optional) root of extracted -dev packages (libva, glib, cairo headers) if they are not installed;
#             without it the glib/cairo flags come from pkg-config
#   LIBDIR    (optional) runtime library directory (default: the multiarch libdir)
set -e
cd "$(dirname "$0")"
: "${GRD_SRC:?set GRD_SRC to the patched gnome-remote-desktop src/ directory}"
CC=${CC:-gcc}
L=${LIBDIR:-/usr/lib/$($CC -print-multiarch 2>/dev/null || echo x86_64-linux-gnu)}
if [ -n "$SYSROOT" ]; then
  SR=$SYSROOT/usr; ML=$(basename "$L")
  INC="-I$SR/include -I$SR/include/glib-2.0 -I$SR/lib/$ML/glib-2.0/include -I$SR/include/cairo"
else
  INC=$(pkg-config --cflags glib-2.0 cairo libva)
fi
CFLAGS="-DVENC_TESTING -O2 -g -Wall -Wextra -Wno-unused-function -Wno-unused-parameter -Wno-sign-compare -I. -I.. -Istubs -I$GRD_SRC $INC"
SW="$GRD_SRC/grd-avc-sw-utils.c"
$CC $CFLAGS -o vaenc-seq vaenc-seq.c ../vaenc-core.c $SW $L/libva.so.2 $L/libva-drm.so.2 $L/libcairo.so.2 $L/libglib-2.0.so.0 -lm
$CC $CFLAGS -o vaenc-check vaenc-check.c $SW $L/libcairo.so.2 $L/libglib-2.0.so.0 -lm
echo built
