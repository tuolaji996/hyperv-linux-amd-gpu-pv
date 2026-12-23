#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 tuolaji996 and contributors
#
# build-grd.sh: build the patched gnome-remote-desktop 50.2 daemon from a pinned upstream checkout plus the
# patch series in patches/. Non-interactive; never uses sudo; never installs outside --prefix; never starts,
# stops or reconfigures any service.
#
# usage: scripts/build-grd.sh --prefix DIR [options]
#   --prefix DIR      install prefix (required, e.g. $HOME/.local/opt/grd-gpupv). The daemon ends up in
#                     DIR/libexec/gnome-remote-desktop-daemon, its compiled-in data dir is DIR/share/gnome-remote-desktop.
#   --work DIR        work directory for the source checkout and the build dir (default: ./grd-work)
#   --src DIR         use an existing upstream clone instead of cloning (it must contain tag 50.2; a new
#                     branch is created, the working tree must be clean)
#   --no-clipboard    omit clipboard fixes, keep the headless logon notification
#   --native-audio    apply native RDP playback changes (default)
#   --no-native-audio keep upstream RDP audio behavior and the headless logon fix
#   --jobs N          ninja -j N (default: ninja's default)
#   --sysroot DIR     extracted -dev packages to build against when they are not installed system-wide
#                     (the reference build did this, see scripts/README.md); default: none (system headers)
#   --print-deps      print the Ubuntu build dependencies (apt package names) and exit
#   -h, --help        this text
# Exit status: 0 success, 1 usage error, 2 dependency/checkout problem, 3 patch did not apply / tree mismatch,
#              4 configure/build/install failed.
# Machine-readable result: once the arguments are parsed, the last line on stdout is always one of
#   RESULT build-grd status=ok build_dir=<meson build dir> prefix=<prefix>
#   RESULT build-grd status=fail exit=<code> build_dir=<dir, empty if not reached> prefix=<prefix>
# (paths are absolute and contain no whitespace; --prefix/--work with whitespace are refused).
set -euo pipefail

UPSTREAM=https://gitlab.gnome.org/GNOME/gnome-remote-desktop.git
TAG=50.2
TAG_COMMIT=60423c896a54e3eacb65bd93167e91c1ce5e648c
TREE_ENCODER=e337fc5f4b22728779d13ab308f8ede87834bc16     # tree after patches/gnome-remote-desktop
TREE_CLIPBOARD=b7dc2e3d29f24bc6aa0f874e1abe45c546783c15   # tree after patches/clipboard on top
# Build dependencies of the reference build (Ubuntu 26.04 package names)
# (build-essential, binutils and python3 are also used by deploy/install.sh: readelf/strings, meson-info.json)
DEPS="build-essential binutils python3 git meson ninja-build pkg-config gcc glslc spirv-tools libcairo2-dev libdrm-dev libepoxy-dev libglib2.0-dev
libglib2.0-bin libei-dev libnotify-dev libsecret-1-dev libsystemd-dev libkrb5-dev libpipewire-0.3-dev systemd-dev
libtss2-dev libxkbcommon-dev libffmpeg-nvenc-dev libfdk-aac-dev freerdp3-dev libwinpr3-dev libfuse3-dev libva-dev
libopus-dev libpolkit-gobject-1-dev libvulkan-dev libx264-dev libdbus-1-dev"

ROOT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
die() { echo "build-grd.sh: ERROR: $1" >&2; exit "${2:-1}"; }
say() { echo "build-grd.sh: $*"; }

PREFIX="" WORK=$PWD/grd-work SRC="" CLIP=1 AUDIO=1 JOBS="" SYSROOT=""
while [ $# -gt 0 ]; do
  case $1 in
    --prefix) PREFIX=${2:?}; shift 2 ;;
    --work) WORK=${2:?}; shift 2 ;;
    --src) SRC=${2:?}; shift 2 ;;
    --no-clipboard) CLIP=0; shift ;;
    --native-audio) AUDIO=1; shift ;;
    --no-native-audio) AUDIO=0; shift ;;
    --jobs) JOBS=${2:?}; shift 2 ;;
    --sysroot) SYSROOT=${2:?}; shift 2 ;;
    --print-deps) echo "${DEPS//$'\n'/ }"; exit 0 ;;
    -h|--help) sed -n '5,27p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument $1 (see --help)" ;;
  esac
done
[ -n "$PREFIX" ] || die "--prefix is required (see --help)"
case "$PREFIX$WORK" in *[[:space:]]*) die "--prefix/--work must not contain whitespace" ;; esac
B=""
result() {
  local rc=$?
  if [ "$rc" = 0 ]; then echo "RESULT build-grd status=ok build_dir=$B prefix=$PREFIX"
  else echo "RESULT build-grd status=fail exit=$rc build_dir=$B prefix=$PREFIX"; fi
}
trap result EXIT
mkdir -p "$PREFIX" "$WORK"
PREFIX=$(readlink -f "$PREFIX"); WORK=$(readlink -f "$WORK")
for t in git meson ninja; do command -v $t >/dev/null || [ -n "$SYSROOT" ] || die "$t not found (build deps: --print-deps)" 2; done

# --- private build environment for a sysroot of extracted -dev packages (reference build) ---
if [ -n "$SYSROOT" ]; then
  SR=$(readlink -f "$SYSROOT"); ML=$(gcc -print-multiarch 2>/dev/null || echo x86_64-linux-gnu)
  export PATH="$SR/usr/bin:$PATH"
  export PYTHONPATH="$SR/usr/lib/python3/dist-packages${PYTHONPATH:+:$PYTHONPATH}"
  export LD_LIBRARY_PATH="$SR/usr/lib/$ML${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  PKG_CONFIG=$(command -v pkgconf || command -v pkg-config) || die 'pkg-config not available in the sysroot or on the host' 2
  export PKG_CONFIG
  export PKG_CONFIG_LIBDIR="$SR/usr/lib/$ML/pkgconfig:$SR/usr/share/pkgconfig:$SR/usr/lib/pkgconfig:/usr/lib/$ML/pkgconfig:/usr/share/pkgconfig"
  unset PKG_CONFIG_PATH PKG_CONFIG_SYSROOT_DIR
  # The sysroot's .pc files carry absolute sysroot paths (make-sysroot.sh rewrites them, as the
  # reference sysroot did). PKG_CONFIG_SYSROOT_DIR stays unset: it would also rewrite the paths of
  # -dev packages that are installed on the host and break the build there.
  export PKG_CONFIG_SYSTEM_INCLUDE_PATH=/nonexistent PKG_CONFIG_SYSTEM_LIBRARY_PATH=/nonexistent
  export CPATH="$SR/usr/include:$SR/usr/include/$ML${CPATH:+:$CPATH}"
  export LIBRARY_PATH="$SR/usr/lib/$ML:/usr/lib/$ML${LIBRARY_PATH:+:$LIBRARY_PATH}"
fi

# --- pinned upstream checkout ---
if [ -z "$SRC" ]; then
  SRC=$WORK/gnome-remote-desktop
  [ -d "$SRC/.git" ] || git clone -q --branch "$TAG" "$UPSTREAM" "$SRC" || die "clone of $UPSTREAM failed" 2
fi
SRC=$(readlink -f "$SRC")
[ "$(git -C "$SRC" rev-parse "$TAG^{commit}" 2>/dev/null)" = "$TAG_COMMIT" ] || \
  die "tag $TAG in $SRC is not $TAG_COMMIT" 2
[ -z "$(git -C "$SRC" status --porcelain --untracked-files=no)" ] || die "$SRC has uncommitted changes" 2
BR=gpupv-$TAG-$(date +%Y%m%d%H%M%S)
git -C "$SRC" checkout -q -b "$BR" "$TAG_COMMIT"
am() {  # am <series dir>
  local d=$1 list=()
  while read -r p; do [ -n "$p" ] && list+=("$d/$p"); done < "$d/series"
  git -C "$SRC" -c user.name=build-grd -c user.email=build-grd@invalid am -q "${list[@]}" || {
    git -C "$SRC" am --abort >/dev/null 2>&1 || true; die "patch series $d does not apply" 3; }
}
am "$ROOT/patches/gnome-remote-desktop"
[ "$(git -C "$SRC" rev-parse 'HEAD^{tree}')" = "$TREE_ENCODER" ] || die "tree after the encoder series differs from $TREE_ENCODER" 3
if [ "$CLIP" = 1 ]; then
  am "$ROOT/patches/clipboard"
  [ "$(git -C "$SRC" rev-parse 'HEAD^{tree}')" = "$TREE_CLIPBOARD" ] || die "tree after the clipboard series differs from $TREE_CLIPBOARD" 3
fi
# Headless sign-in is independent of the optional audio and clipboard changes.
apply_rdp_series() {
  local name=$1 expected
  if [ "$CLIP" = 1 ]; then
    expected=$(sed -n 's/^result tree after [0-9]*: *//p' "$ROOT/patches/$name/BASE")
  else
    expected=$(sed -n 's/^without clipboard result: *//p' "$ROOT/patches/$name/BASE")
  fi
  am "$ROOT/patches/$name"
  [ "$(git -C "$SRC" rev-parse 'HEAD^{tree}')" = "$expected" ] || die "unexpected tree after $name" 3
}
apply_rdp_series logon
if [ "$AUDIO" = 1 ]; then
  apply_rdp_series audio
fi
say "source $SRC branch $BR, tree $(git -C "$SRC" rev-parse --short 'HEAD^{tree}') (verified)"

# --- configure / build / install (same options as the reference build) ---
B=$WORK/build-$BR
meson setup "$B" "$SRC" --prefix="$PREFIX" -Dbuildtype=debugoptimized \
  -Dman=false -Dtests=false -Dvnc=false -Dsystemd=false -Drdp=true -Dx264=enabled \
  -Dconf_dir="$PREFIX/etc/gnome-remote-desktop" -Ddbus_sys_dir="$PREFIX/share/dbus-1/system.d" \
  -Dsystemd_user_unit_dir="$PREFIX/lib/systemd/user" -Dsystemd_system_unit_dir="$PREFIX/lib/systemd/system" \
  -Dsystemd_sysusers_dir="$PREFIX/lib/sysusers.d" -Dsystemd_tmpfiles_dir="$PREFIX/lib/tmpfiles.d" \
  || die "meson setup failed" 4
ninja -C "$B" ${JOBS:+-j "$JOBS"} || die "build failed" 4
meson install -C "$B" >/dev/null || die "meson install failed" 4

D=$PREFIX/libexec/gnome-remote-desktop-daemon
[ -x "$D" ] || die "$D missing after install" 4
linked=$(env -u LD_LIBRARY_PATH ldd "$D") || die "cannot inspect runtime dependencies in $D" 4
if [[ $linked == *'not found'* ]]; then printf '%s\n' "$linked" >&2; die "unresolved runtime libraries in $D" 4; fi
if [[ -n $SYSROOT && $linked == *"$SR/"* ]]; then die "runtime library in the build sysroot" 4; fi
env -u LD_LIBRARY_PATH "$D" --version
grep -q GRD_AVC_HW_HELPER "$D" || die "$D lacks the hardware helper client" 4
say "build dir (for deploy/install.sh): $B"
say "done: $D"
