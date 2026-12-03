#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# GPUPV_DEV_DIR=/path/to/build-and-prefix snapshot-selfcontained.sh /path/to/snapshot
# Hide the development tree in a private namespace and start the installed daemon.
set -euo pipefail

die() { printf '%s\n' "$*" >&2; exit 1; }

if [[ ${1:-} == --inside ]]; then
  snap=$2
  dev=$3
  daemon=$snap/bin/gnome-remote-desktop-daemon
  [[ -z $(ls -A -- "$dev") ]] || die "Development tree is visible"
  for binary in "$daemon" "$snap/helper/grd-vaenc-next"; do
    links=$(ldd "$binary")
    if [[ $links == *'not found'* || $links == *"$dev/"* ]]; then
      die "Unresolved or build-tree library in $binary"
    fi
  done
  "$daemon" --version

  export GPUPV_GRD_DATA_DIR=$snap/share/gnome-remote-desktop
  export GPUPV_ISO_DIR=$4/iso GPUPV_ISO_GALLIUM=llvmpipe
  export GIO_USE_VFS=local
  kit=$5
  "$kit/isolate-grd.sh" "$daemon" --headless --rdp-port 3393 > "$4/daemon.log" 2>&1 &
  runner=$!
  for ((i=0; i<40; i++)); do
    kill -0 "$runner" 2>/dev/null || die "Snapshot daemon stopped before it could listen"
    if [[ -n $(ss -Hltn 'sport = :3393') ]]; then
      "$kit/../gpupv-ctl" probe 3393
      exit 0
    fi
    sleep 0.5
  done
  die "Snapshot daemon did not listen on isolated port 3393"
fi

[[ $# == 1 ]] || die "Usage: GPUPV_DEV_DIR=/path/to/build-and-prefix $0 /path/to/snapshot"
snapshot=$(realpath -e -- "$1")
development=$(realpath -e -- "${GPUPV_DEV_DIR:?set GPUPV_DEV_DIR to a directory containing both the build tree and the compiled-in data directory}")
case $development in /|/tmp|/var|/usr|/run|/home|"$HOME") die "Select a dedicated development directory" ;; esac
[[ -d $development && $snapshot != "$development" && $snapshot != "$development/"* ]] ||
  die "The snapshot must be outside GPUPV_DEV_DIR"
manifest=$snapshot/MANIFEST
grep -qx 'grd_data_relocatable=1' "$manifest" || die "Snapshot lacks runtime data directory support"
data_dir=$(sed -n 's/^grd_data_dir=//p' "$manifest")
build_dir=$(sed -n 's/^build_dir=//p' "$manifest")
[[ $data_dir == "$development/"* && $build_dir == "$development/"* ]] ||
  die "GPUPV_DEV_DIR must contain the recorded build and compiled-in data paths"
test -r "$snapshot/share/gnome-remote-desktop/shaders/grd-avc-dual-view_opt.spv"

kit=$(dirname "$(realpath -e -- "$0")")
work=$(mktemp -d /tmp/gpupv-snapshot.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
if ! timeout 60 bwrap --die-with-parent --unshare-pid --unshare-net --dev-bind / / \
    --proc /proc --tmpfs "$development" -- "$kit/snapshot-selfcontained.sh" \
    --inside "$snapshot" "$development" "$work" "$kit"; then
  [[ ! -f $work/daemon.log ]] || tail -25 "$work/daemon.log" >&2
  exit 1
fi
printf '%s\n' 'Snapshot served the RDP probe with the build and compiled-in data paths hidden.'
