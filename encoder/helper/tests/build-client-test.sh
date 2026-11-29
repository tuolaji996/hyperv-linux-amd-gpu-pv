#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Builds grd-client-test with the patched tree's src/grd-avc-hw-helper.c (unchanged) and the system GLib.
# Environment:
#   GRD_SRC    (required) src/ directory of the patched gnome-remote-desktop tree
#   GRD_BUILD  (required) its meson build directory (for config.h)
#   SYSROOT    (optional) root of extracted -dev packages if the glib/gio headers are not installed;
#              without it the flags come from pkg-config
set -e
cd "$(dirname "$0")"
: "${GRD_SRC:?set GRD_SRC}" "${GRD_BUILD:?set GRD_BUILD}"
L=${LIBDIR:-/usr/lib/$(gcc -print-multiarch 2>/dev/null || echo x86_64-linux-gnu)}
if [ -n "$SYSROOT" ]; then
  SR=$SYSROOT/usr; ML=$(basename "$L")
  INC="-I$SR/include/glib-2.0 -I$SR/lib/$ML/glib-2.0/include -I$SR/include/gio-unix-2.0"
else
  INC=$(pkg-config --cflags gio-unix-2.0)
fi
gcc -O1 -g -Wall -D_GNU_SOURCE -I"$GRD_BUILD" -I"$GRD_SRC" $INC \
  -o grd-client-test grd-client-test.c "$GRD_SRC/grd-avc-hw-helper.c" $L/libgio-2.0.so.0 $L/libgobject-2.0.so.0 $L/libglib-2.0.so.0
echo built
