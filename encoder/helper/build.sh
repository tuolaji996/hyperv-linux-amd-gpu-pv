#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Builds grd-vaenc-next (and grd-vaenc-next-testing with the VENC_TESTING hooks, never for production).
# Link dependencies: libva.so.2, libva-drm.so.2, libc (pthread). Tested with system libva 2.23.
#
# usage: build.sh [--out DIR] [--sysroot DIR] [--print-deps]
#   --out DIR       output directory (default: $OUT_DIR, else this directory); an out-of-tree one also
#                   receives the wrappers, so it can be passed to deploy/install.sh as the helper dir
#   --sysroot DIR   root of extracted -dev packages providing <va/va.h> when libva-dev is not installed
#                   (headers from DIR/usr/include; the reference build used such a sysroot). Default: $SYSROOT.
#   --print-deps    print the Ubuntu build dependencies (apt package names) and exit
# Environment (optional): LIBDIR (runtime libva.so.2 / libva-drm.so.2, default: the multiarch libdir), CC.
# Exit status: 0 built, 1 usage error, other: compiler failure.
set -e
while [ $# -gt 0 ]; do
  case $1 in
    --out) OUT_DIR=${2:?--out needs a directory}; shift 2 ;;
    --sysroot) SYSROOT=${2:?--sysroot needs a directory}; shift 2 ;;
    --print-deps) echo gcc libva-dev; exit 0 ;;
    -h|--help) sed -n '3,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "build.sh: unknown argument $1" >&2; exit 1 ;;
  esac
done
d=$(cd "$(dirname "$0")" && pwd)
OUT_DIR=${OUT_DIR:-$d}
CC=${CC:-gcc}
LIBDIR=${LIBDIR:-/usr/lib/$($CC -print-multiarch 2>/dev/null || echo x86_64-linux-gnu)}
INC=${SYSROOT:+-I$SYSROOT/usr/include}
mkdir -p "$OUT_DIR"
cd "$d"
$CC -O2 -g -Wall -Wextra -Wno-unused-function -Wno-sign-compare -Wformat=2 $INC \
    -o "$OUT_DIR/grd-vaenc-next" grd-vaenc-next.c vaenc-core.c $LIBDIR/libva.so.2 $LIBDIR/libva-drm.so.2 -lpthread
# test build with the VENC_TESTING hooks (forced self-check mismatch etc.), never for production
$CC -O2 -g -Wall -Wextra -Wno-unused-function -Wno-sign-compare -Wformat=2 $INC -DVENC_TESTING \
    -o "$OUT_DIR/grd-vaenc-next-testing" grd-vaenc-next.c vaenc-core.c $LIBDIR/libva.so.2 $LIBDIR/libva-drm.so.2 -lpthread
# An out-of-tree --out directory becomes a complete helper dir for deploy/install.sh: binary + wrappers
# (helper-ns.conf is machine specific and must be created there from helper-ns.conf.example).
if [ "$(cd "$OUT_DIR" && pwd)" != "$d" ]; then
  install -m 755 helper-bwrap.sh helper-ns.sh "$OUT_DIR/"
fi
echo built
