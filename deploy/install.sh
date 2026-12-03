#!/bin/bash
# install.sh <grd build dir> <helper dir>
#   Copies a self-contained snapshot of the custom gnome-remote-desktop daemon and the hardware AVC
#   helper into ~/.local/lib/gpupv/<version>/, switches ~/.local/lib/gpupv/current to it atomically
#   (the previous target is kept as ~/.local/lib/gpupv/previous), installs ~/.local/bin/gpupv-ctl and
#   the gpupv-auto-rollback.service user unit.
#   It NEVER restarts or reconfigures gnome-remote-desktop-headless.service. A running custom daemon keeps
#   using its old binary until the next `gpupv-ctl <mode>`.
#
# install.sh --activate <version>   point `current` at an already installed version (e.g. the previous one)
# install.sh --list                 list installed versions
#
# Env (tests only): GPUPV_LIB_DIR (default ~/.local/lib/gpupv), GPUPV_BIN_DIR (default ~/.local/bin),
#                   GPUPV_NO_UNITS=1 (do not install the auto-rollback unit), GPUPV_DATA_LINK=0 (no GRD_DATA_DIR link)
# Idempotent: identical inputs (content hash) reuse the installed version instead of making a new one.
set -euo pipefail
umask 022
trap 'echo "install.sh: ERROR: unexpected failure at line $LINENO: $BASH_COMMAND" >&2' ERR
# SPDX-License-Identifier: GPL-2.0-or-later

LIB=${GPUPV_LIB_DIR:-$HOME/.local/lib/gpupv}
BIN=${GPUPV_BIN_DIR:-$HOME/.local/bin}
KIT=$(dirname "$(readlink -f "$0")")
KEEP=4   # installed versions kept (current and previous are never pruned)

die() { echo "install.sh: ERROR: $*" >&2; exit 1; }
say() { echo "install.sh: $*"; }

switch_current() {   # $1 = version directory name
  local v=$1 old=""
  [ -d "$LIB/$v" ] || die "no such version: $LIB/$v"
  [ -L "$LIB/current" ] && old=$(readlink "$LIB/current")
  if [ -n "$old" ] && [ "$old" != "$v" ]; then
    ln -sfn "$old" "$LIB/.previous.tmp" && mv -T "$LIB/.previous.tmp" "$LIB/previous"
  fi
  ln -sfn "$v" "$LIB/.current.tmp" && mv -T "$LIB/.current.tmp" "$LIB/current"
  say "current -> $v${old:+ (previous: $old)}"
}

case ${1:-} in
  --list)
    for d in "$LIB"/*/; do [ -L "${d%/}" ] || { [ -f "$d/MANIFEST" ] && basename "$d"; }; done
    echo "current -> $(readlink "$LIB/current" 2>/dev/null || echo none)"
    echo "previous -> $(readlink "$LIB/previous" 2>/dev/null || echo none)"
    exit 0 ;;
  --activate)
    [ $# -eq 2 ] || die "usage: install.sh --activate <version>"
    [ -f "$LIB/$2/MANIFEST" ] || die "$LIB/$2 is not an installed snapshot"
    switch_current "$2"
    say "restart onto it with: gpupv-ctl <avc444|avc420|software> (only if the custom daemon is in use)"
    exit 0 ;;
  -h|--help|"")
    sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; [ -n "${1:-}" ]; exit $? ;;
esac

[ $# -eq 2 ] || die "usage: install.sh <grd build dir> <helper dir>"
BUILD=$(readlink -f "$1"); HELPER=$(readlink -f "$2")
DAEMON_SRC=$BUILD/src/gnome-remote-desktop-daemon
[ -x "$DAEMON_SRC" ] || die "$DAEMON_SRC missing or not executable"
[ -x "$HELPER/grd-vaenc-next" ] || die "$HELPER/grd-vaenc-next missing or not executable"
[ -r "$HELPER/helper-ns.conf" ] || die "$HELPER/helper-ns.conf missing"
# Helper wrappers: helper-bwrap.sh (preferred; bubblewrap is allowed user namespaces by Ubuntu's stock
# bwrap-userns-restrict AppArmor profile) and/or helper-ns.sh (unshare -Urm; denied under systemd --user
# unless an AppArmor profile allows it). gpupv-ctl decides at switch time which one works in the service.
WRAPPERS=()
for w in helper-bwrap.sh helper-ns.sh; do
  [ -r "$HELPER/$w" ] || continue
  grep -qE '/home/[A-Za-z]' "$HELPER/$w" && die "$w contains a hard-coded home directory path"
  grep -q 'NEXT_HELPER_BIN' "$HELPER/$w" || die "$w does not honour NEXT_HELPER_BIN (needed for the no-op preflight test)"
  WRAPPERS+=("$w")
done
[ ${#WRAPPERS[@]} -gt 0 ] || die "no helper wrapper (helper-bwrap.sh / helper-ns.sh) in $HELPER"

# helper-ns.conf: only the two documented keys, read without executing it
AMD_SO_DIR=$(sed -n 's/^AMD_SO_DIR=//p' "$HELPER/helper-ns.conf" | tail -1)
DRIVER_STORE_DIR=$(sed -n 's/^DRIVER_STORE_DIR=//p' "$HELPER/helper-ns.conf" | tail -1)
[ -n "$AMD_SO_DIR" ] && [ -n "$DRIVER_STORE_DIR" ] || die "helper-ns.conf lacks AMD_SO_DIR/DRIVER_STORE_DIR"
# The helper wrappers mount AMD_SO_DIR OVER the driver-store directory (unless both are the same directory),
# so it must hold the D3D12 user-mode driver as well as the encoder library.
for so in amdxc64.so libamdenc64.so; do
  [ -f "$AMD_SO_DIR/$so" ] || die "AMD_SO_DIR=$AMD_SO_DIR (helper-ns.conf) lacks $so: it must contain BOTH amdxc64.so and libamdenc64.so (or be the driver-store directory itself)"
done
[ -d "$DRIVER_STORE_DIR" ] || say "WARNING: driver store dir $DRIVER_STORE_DIR missing"

SRC=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["directories"]["source"])' \
      "$BUILD/meson-info/meson-info.json" 2>/dev/null || true)

# Compiled-in data/shader dirs (meson: GRD_DATA_DIR, GRD_SHADER_DIR = $prefix/share/gnome-remote-desktop[/shaders]).
# These are the fallback paths for Vulkan shaders and CUDA PTX files.
cdef() { sed -n "s/^#define $1 \"\\(.*\\)\"$/\\1/p" "$BUILD/config.h" 2>/dev/null; }
GRD_DATA_DIR=$(cdef GRD_DATA_DIR); GRD_SHADER_DIR=$(cdef GRD_SHADER_DIR)
[ -n "$GRD_DATA_DIR" ] || GRD_DATA_DIR=$(strings "$DAEMON_SRC" | grep -m1 '/share/gnome-remote-desktop$' || true)
[ -n "$GRD_SHADER_DIR" ] || GRD_SHADER_DIR=$GRD_DATA_DIR/shaders
grep -qF "$GRD_DATA_DIR" "$DAEMON_SRC" || die "GRD_DATA_DIR $GRD_DATA_DIR from config.h is not in the binary (stale build dir?)"
[ "$GRD_SHADER_DIR" = "$GRD_DATA_DIR/shaders" ] || die "unexpected GRD_SHADER_DIR $GRD_SHADER_DIR (not \$GRD_DATA_DIR/shaders)"
RELOCATABLE=0
if grep -aqF GPUPV_GRD_DATA_DIR "$DAEMON_SRC"; then RELOCATABLE=1; fi

# data files for share/gnome-remote-desktop (same layout as a meson install)
SHADERS=$( (ls "$SRC"/src/shaders/*_opt.spv "$BUILD"/src/shaders/*_opt.spv 2>/dev/null || true) | head -n 1)
[ -n "$SHADERS" ] || die "no compiled shader (*_opt.spv) in $SRC/src/shaders or $BUILD/src/shaders"
PTX=$(ls "$SRC"/data/*.ptx 2>/dev/null || true)

# Idempotency: the content hash of everything that goes into a snapshot. Same inputs -> reuse that version.
INPUTS=("$DAEMON_SRC" "$HELPER/grd-vaenc-next" "$HELPER/helper-ns.conf" "$KIT/gpupv-preflight" "$SHADERS" $PTX)
for w in "${WRAPPERS[@]}"; do INPUTS+=("$HELPER/$w"); done
[ -f "$BUILD/data/grd.conf" ] && INPUTS+=("$BUILD/data/grd.conf")
CONTENT=$(sha256sum "${INPUTS[@]}" | awk '{print $1}' | sha256sum | cut -c1-12)
mkdir -p "$LIB"
EXISTING=""
for m in "$LIB"/*/MANIFEST; do
  [ -f "$m" ] && [ ! -L "$(dirname "$m")" ] && grep -qx "content=$CONTENT" "$m" && EXISTING=$(basename "$(dirname "$m")")
done

if [ -n "$EXISTING" ]; then
  say "identical inputs already installed as $EXISTING (content $CONTENT): no new snapshot"
  [ "$(readlink "$LIB/current" 2>/dev/null)" = "$EXISTING" ] || switch_current "$EXISTING"
else
REV=nogit
if [ -n "$SRC" ] && git -C "$SRC" rev-parse --short HEAD >/dev/null 2>&1; then
  REV=g$(git -C "$SRC" rev-parse --short HEAD)
  [ -z "$(git -C "$SRC" status --porcelain --untracked-files=no 2>/dev/null)" ] || REV=$REV-dirty
fi
VER=$(date +%Y%m%d-%H%M%S)-$REV
STAGE=$LIB/.staging-$VER
rm -rf "$STAGE"; trap 'rm -rf "$STAGE"' EXIT
DS=$STAGE/share/gnome-remote-desktop
mkdir -p "$STAGE/bin" "$STAGE/helper" "$STAGE/libexec" "$DS/shaders" "$STAGE/share/ref"

cp -p "$DAEMON_SRC" "$STAGE/bin/gnome-remote-desktop-daemon"
cp -p "$HELPER/grd-vaenc-next" "$STAGE/helper/grd-vaenc-next"
for w in "${WRAPPERS[@]}"; do cp -p "$HELPER/$w" "$STAGE/helper/$w"; chmod 755 "$STAGE/helper/$w"; done
printf '# written by install.sh from %s\nAMD_SO_DIR=%s\nDRIVER_STORE_DIR=%s\n' \
  "$HELPER/helper-ns.conf" "$AMD_SO_DIR" "$DRIVER_STORE_DIR" > "$STAGE/helper/helper-ns.conf"
install -m 755 "$KIT/gpupv-preflight" "$STAGE/libexec/gpupv-preflight"
cp -p "$SHADERS" "$DS/shaders/"
for f in $PTX; do cp -p "$f" "$DS/"; done
[ -f "$BUILD/data/grd.conf" ] && cp -p "$BUILD/data/grd.conf" "$DS/"
# reference copies (the daemon uses the system-installed schema; keys are checked below)
for f in src/org.gnome.desktop.remote-desktop.gschema.xml src/org.gnome.desktop.remote-desktop.enums.xml; do
  [ -f "$BUILD/$f" ] && cp -p "$BUILD/$f" "$STAGE/share/ref/"
done

# ---- verification of the staged snapshot ----
D=$STAGE/bin/gnome-remote-desktop-daemon
LDD=$(ldd "$D")
if grep -q 'not found' <<<"$LDD"; then echo "$LDD" | grep 'not found' >&2; die "unresolved libraries"; fi
if grep -E "=> $HOME/" <<<"$LDD" >&2; then die "daemon resolves libraries from \$HOME (snapshot not self-contained)"; fi
if grep -E "=> $HOME/" <<<"$(ldd "$STAGE/helper/grd-vaenc-next")" >&2; then die "helper resolves libraries from \$HOME"; fi
DVER=$("$D" --version 2>&1) || die "daemon --version failed: $DVER"
"$D" --help >/dev/null 2>&1 || die "daemon --help failed"
grep -q 'GRD_AVC_HW_HELPER' "$D" || die "daemon lacks GRD_AVC_HW_HELPER support (not the custom build?)"
if [ -f "$STAGE/share/ref/org.gnome.desktop.remote-desktop.gschema.xml" ]; then
  if ! diff -q <(grep -o 'key name="[^"]*"' "$STAGE/share/ref/org.gnome.desktop.remote-desktop.gschema.xml" | sort) \
               <(grep -o 'key name="[^"]*"' /usr/share/glib-2.0/schemas/org.gnome.desktop.remote-desktop.gschema.xml | sort) >/dev/null; then
    die "the build's GSettings keys differ from the system schema; the snapshot would need its own schema dir"
  fi
fi
RUNPATH=$(readelf -d "$D" | sed -n 's/.*RUNPATH.*\[\(.*\)\]/\1/p')
[ -n "$RUNPATH" ] && say "NOTE: RUNPATH $RUNPATH is unused at run time (verified: all libraries resolve to system paths)"

{
  echo "version=$VER"
  echo "content=$CONTENT"
  echo "daemon_version=$DVER"
  echo "source=${SRC:-unknown} rev=$REV"
  echo "build_dir=$BUILD"
  echo "helper_dir=$HELPER"
  echo "wrappers=${WRAPPERS[*]}"
  echo "grd_data_dir=$GRD_DATA_DIR"
  echo "grd_data_relocatable=$RELOCATABLE"
  echo "installed=$(date -Is)"
  (cd "$STAGE" && find . -type f ! -name MANIFEST -print0 | sort -z | xargs -0 sha256sum)
} > "$STAGE/MANIFEST"
chmod -R a-w "$STAGE"/bin "$STAGE"/helper "$STAGE"/libexec "$STAGE"/share
mv -T "$STAGE" "$LIB/$VER"; trap - EXIT
say "snapshot $LIB/$VER ($DVER, wrappers: ${WRAPPERS[*]}, content $CONTENT)"
switch_current "$VER"
fi

# If the compiled-in directory is missing, link it to the snapshot's data dir (through `current`, so it
# follows snapshot switches). Also done for relocatable builds: install.sh switches `current` without
# rewriting encoder.conf, so until the next `gpupv-ctl <mode>` writes GPUPV_GRD_DATA_DIR, a restart of the
# unit (crash, reboot) runs the new daemon with the old configuration and needs this fallback.
# Never replaces an existing directory or a foreign symlink. GPUPV_DATA_LINK=0 (tests) skips this.
LINKT=$LIB/current/share/gnome-remote-desktop
if [ "${GPUPV_DATA_LINK:-1}" = 1 ]; then
  if [ -L "$GRD_DATA_DIR" ]; then
    cur_t=$(readlink "$GRD_DATA_DIR")
    case $cur_t in
      */gpupv/current/share/gnome-remote-desktop) [ "$cur_t" = "$LINKT" ] || { ln -sfn "$LINKT" "$GRD_DATA_DIR.tmp" && mv -T "$GRD_DATA_DIR.tmp" "$GRD_DATA_DIR"; } ;;
      *) say "WARNING: $GRD_DATA_DIR is a symlink to $cur_t (not ours); left alone" ;;
    esac
  elif [ -e "$GRD_DATA_DIR" ]; then
    say "NOTE: $GRD_DATA_DIR exists (not ours); left alone"
  else
    case $GRD_DATA_DIR in "$HOME"/*) ;; *) die "GRD_DATA_DIR $GRD_DATA_DIR is outside \$HOME and missing; cannot create it without root" ;; esac
    mkdir -p "$(dirname "$GRD_DATA_DIR")" && ln -s "$LINKT" "$GRD_DATA_DIR"
    say "created $GRD_DATA_DIR -> $LINKT (compiled-in data/shader dir of this build)"
  fi
  sh=$(basename "$SHADERS")
  if cmp -s "$GRD_SHADER_DIR/$sh" "$LIB/current/share/gnome-remote-desktop/shaders/$sh"; then
    say "compiled-in GRD_SHADER_DIR resolves: $GRD_SHADER_DIR/$sh -> $(readlink -f "$GRD_SHADER_DIR/$sh")"
  else
    say "WARNING: $GRD_SHADER_DIR/$sh does not resolve to the snapshot's shader"
  fi
fi

# prune old versions (never current/previous)
cur=$(readlink "$LIB/current" || true); prev=$(readlink "$LIB/previous" 2>/dev/null || true)
mapfile -t vers < <(cd "$LIB" && ls -1d 2*/ 2>/dev/null | sed 's#/$##' | sort -r)
n=0
for v in "${vers[@]}"; do
  n=$((n+1)); [ $n -le $KEEP ] && continue
  [ "$v" = "$cur" ] || [ "$v" = "$prev" ] && continue
  chmod -R u+w "$LIB/$v" && rm -rf "${LIB:?}/$v" && say "pruned $v"
done

# gpupv-ctl (atomic replace, only if changed) and the auto-rollback unit
mkdir -p "$BIN"
if ! cmp -s "$KIT/gpupv-ctl" "$BIN/gpupv-ctl"; then
  install -m 755 "$KIT/gpupv-ctl" "$BIN/.gpupv-ctl.tmp" && mv -f "$BIN/.gpupv-ctl.tmp" "$BIN/gpupv-ctl"
  say "installed $BIN/gpupv-ctl"
fi
if [ "${GPUPV_NO_UNITS:-0}" != 1 ]; then
  "$BIN/gpupv-ctl" install-units
fi
say "done. Nothing was restarted. Next: $BIN/gpupv-ctl status ; $BIN/gpupv-ctl avc444"
