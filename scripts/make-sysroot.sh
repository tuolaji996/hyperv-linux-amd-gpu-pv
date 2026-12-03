#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail
export LC_ALL=C

usage() {
  cat <<'HELP'
Usage: scripts/make-sysroot.sh --out DIR

Resolve the Ubuntu 26.04 build dependencies with APT and extract the missing
packages into a new directory. Uses APT's configured, signed package indexes.
Requires current package indexes and access to Ubuntu universe and multiverse.
libfdk-aac-dev comes from multiverse and carries its own licence terms.

The build scripts use this directory with --sysroot DIR. The compiled binaries
also need their Ubuntu runtime libraries available on the system.
HELP
}
case ${1:-} in
  -h|--help) usage; exit 0 ;;
  --out) if [[ $# != 2 ]]; then usage >&2; exit 1; fi ;;
  *) usage >&2; exit 1 ;;
esac

here=$(realpath "$(dirname "$0")")
destination=$(realpath -m -- "$2")
case $destination in *[[:space:]]*) echo 'Sysroot path must not contain whitespace' >&2; exit 1 ;; esac
if [[ -e $destination || -L $destination ]]; then
  printf 'Choose a new sysroot directory. Already exists: %s\n' "$destination" >&2
  exit 1
fi
parent=$(dirname "$destination")
mkdir -p "$parent"
scratch=$(mktemp -d "$parent/.gpupv-sysroot.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir "$scratch/download" "$scratch/root"

package_names=$("$here/build-grd.sh" --print-deps)
package_names+=" $("$here/build-helper.sh" --print-deps)"
read -r -a build_dependencies <<< "$package_names"
# GIO's pkg-config metadata names the schema compiler and the D-Bus code
# generator. Carry the tool packages even when they are already installed.
apt-get -s --no-install-recommends install "${build_dependencies[@]}" > "$scratch/plan"
for tool_package in libglib2.0-0t64 libglib2.0-dev-bin; do
  if ! awk -v package="$tool_package" '$1 == "Inst" && $2 == package {found=1} END {exit !found}' "$scratch/plan"; then
    apt-get -s --reinstall --no-install-recommends install "$tool_package" >> "$scratch/plan"
  fi
done
# APT's Inst lines identify package, architecture (when needed) and resolved version.
awk '/^Inst / {
  for (field = 3; field <= NF; field++) {
    if (substr($field, 1, 1) == "(") {
      version = substr($field, 2)
      sub(/\)$/, "", version)
      print $2 "=" version
      break
    }
  }
}' "$scratch/plan" | sort -u > "$scratch/root/.gpupv-sysroot"
mapfile -t packages < "$scratch/root/.gpupv-sysroot"
if (( ${#packages[@]} )); then
  (cd "$scratch/download" && apt-get download "${packages[@]}") >&2
  for package in "$scratch/download"/*.deb; do
    dpkg-deb --extract "$package" "$scratch/root"
  done
fi
if command -v dpkg-architecture >/dev/null; then
  triplet=$(dpkg-architecture -qDEB_HOST_MULTIARCH)
else
  triplet=$(basename "$(find "$scratch/root/usr/lib" -mindepth 1 -maxdepth 1 -type d -name '*-linux-*' -print -quit)")
fi
# Extracted development links may refer to a SONAME from an already installed
# runtime package. Let the linker follow that system library from the sysroot.
libdir=$scratch/root/usr/lib/$triplet
shopt -s globstar nullglob
for link in "$libdir"/**/*.so; do
  if [[ ! -L $link || -e $link ]]; then continue; fi
  target=$(realpath -ms -- "$(dirname "$link")/$(readlink "$link")")
  soname=${target#"$libdir"/}
  if [[ $soname =~ ^lib[[:alnum:]_.+-]+\.so\.[[:digit:].]+$ && -f /usr/lib/$triplet/$soname && ! -L $target ]]; then
    ln -s "/usr/lib/$triplet/$soname" "$target"
  fi
done
# Point the extracted pkg-config files at the final sysroot location. Only these
# files are rewritten: .pc files of -dev packages already installed on the host
# keep their /usr paths. (PKG_CONFIG_SYSROOT_DIR would rewrite those as well and
# break builds on hosts that already have some of the -dev packages.)
for pcdir in "$scratch/root/usr/lib/$triplet/pkgconfig" "$scratch/root/usr/lib/pkgconfig" "$scratch/root/usr/share/pkgconfig"; do
  [[ -d $pcdir ]] || continue
  for pc in "$pcdir"/*.pc; do
    [[ -f $pc && ! -L $pc ]] || continue
    GPUPV_SYSROOT=$destination perl -pi -e '
      BEGIN { $d = $ENV{GPUPV_SYSROOT} }
      if (/^[A-Za-z0-9_.]+=/) { s{^([A-Za-z0-9_.]+=)/usr(?=/|$)}{$1$d/usr} }
      elsif (/^(Cflags|Libs)(\.private)?:/) { s{(?<=[\s:])(-[IL])/usr/}{$1$d/usr/}g }
    ' "$pc"
  done
done
mv -nT -- "$scratch/root" "$destination"
if [[ -d $scratch/root ]]; then
  echo 'The output directory appeared during extraction' >&2
  exit 1
fi
printf '# Added %s packages. Pass --sysroot %q to either build script.\n' "${#packages[@]}" "$destination"
# The variables expand when the emitted shell commands are sourced.
# shellcheck disable=SC2016
printf 'export PATH=%q:$PATH\n' "$destination/usr/bin"
printf 'export PKG_CONFIG_LIBDIR=%q\n' \
  "$destination/usr/lib/$triplet/pkgconfig:$destination/usr/share/pkgconfig:/usr/lib/$triplet/pkgconfig:/usr/share/pkgconfig"
# shellcheck disable=SC2016
printf 'export CPATH=%q${CPATH:+:$CPATH}\n' "$destination/usr/include:$destination/usr/include/$triplet"
# shellcheck disable=SC2016
printf 'export LIBRARY_PATH=%q${LIBRARY_PATH:+:$LIBRARY_PATH}\n' "$destination/usr/lib/$triplet"
