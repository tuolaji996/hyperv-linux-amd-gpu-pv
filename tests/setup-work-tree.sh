#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Build the isolated test layout without installing or restarting a service.
set -euo pipefail
repo=$(realpath "$(dirname "$0")/..")
work=${GPUPV_WORK:-}
sysroot='' conf='' source_repo='' jobs=''
while (( $# )); do
  case $1 in
    --work) work=${2:?work directory required}; shift 2 ;;
    --sysroot) sysroot=${2:?sysroot required}; shift 2 ;;
    --helper-conf) conf=${2:?helper configuration required}; shift 2 ;;
    --source) source_repo=${2:?upstream repository required}; shift 2 ;;
    --jobs) jobs=${2:?job count required}; shift 2 ;;
    -h|--help)
      echo 'Usage: tests/setup-work-tree.sh --work DIR [--sysroot DIR] [--helper-conf FILE] [--source UPSTREAM] [--jobs N]'
      exit 0 ;;
    *) printf 'Unknown argument %s\n' "$1" >&2; exit 2 ;;
  esac
done
: "${work:?set GPUPV_WORK or pass --work}"
work=$(realpath -m -- "$work")
case $work in *[[:space:]]*) echo 'Build work directory must not contain whitespace' >&2; exit 2 ;; esac
if [[ $work == / || $work == "$repo" ]]; then echo 'Choose a dedicated build work directory' >&2; exit 2; fi

mkdir -p "$work"/{build,results}
exec {lock}>"$work/regression.lock"
flock -n "$lock" || { echo 'A build or test run owns the work directory' >&2; exit 1; }
layout=$work/build/grd-next
if [[ -e $layout && ! -L $layout ]]; then
  printf 'The existing build directory %s cannot be replaced. Use another work directory.\n' "$layout" >&2
  exit 1
fi

grd_args=(--prefix "$work/prefix-grd" --work "$work/build/grd-work")
helper_args=(--out "$work/helper-next")
if [[ -n $sysroot ]]; then grd_args+=(--sysroot "$sysroot"); helper_args+=(--sysroot "$sysroot"); fi
if [[ -n $jobs ]]; then grd_args+=(--jobs "$jobs"); fi
if [[ -n $conf ]]; then helper_args+=(--conf "$conf"); fi
if [[ -n $source_repo ]]; then
  # build-grd creates a branch. Keep that checkout inside the test work tree.
  local_source=$work/build/grd-work/gnome-remote-desktop
  if [[ ! -d $local_source/.git ]]; then git clone -q -- "$source_repo" "$local_source"; fi
  grd_args+=(--src "$local_source")
fi
log=$work/build/build-grd.log
"$repo/scripts/build-grd.sh" "${grd_args[@]}" | tee "$log"
build=$(sed -n 's/^RESULT build-grd status=ok build_dir=\([^ ]*\) prefix=.*/\1/p' "$log")
if [[ ! -x $build/src/gnome-remote-desktop-daemon ]]; then
  echo 'The daemon build did not report a usable build directory' >&2
  exit 1
fi
"$repo/scripts/build-helper.sh" "${helper_args[@]}"
ln -sfnT -- "$build" "$layout"
printf 'Work tree ready at %s\n' "$work"
