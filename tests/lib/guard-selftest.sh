#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
set -euo pipefail
guard=$(realpath "$(dirname "$0")/test-env.sh")
scratch=${1:?scratch directory required}
mkdir -p "$scratch"/{home/.local/share,live/gnome-remote-desktop,test,aliased-test}
touch "$scratch/password" "$scratch/live/gnome-remote-desktop/password"
ln -s "$scratch/live" "$scratch/alias"
ln -s "$scratch/live/gnome-remote-desktop" "$scratch/aliased-test/gnome-remote-desktop"
ln -s "$scratch/live/gnome-remote-desktop/password" "$scratch/aliased-password"
defaults=(HOME="$scratch/home" XDG_DATA_HOME="$scratch/live"
          GPUPV_WORK="$scratch" GRD_TEST_DATA_DIR="$scratch/test"
          RDP_TEST_PASSWORD_FILE="$scratch/password")
expect() {
  local want=$1 name=$2 rc=0
  shift 2
  # shellcheck disable=SC2016
  env -i PATH=/usr/bin:/bin "${defaults[@]}" "$@" sh -c '. "$1"' sh "$guard" > "$scratch/result" 2>&1 || rc=$?
  if [[ $rc != "$want" ]]; then
    printf '%s: got exit %s, expected %s\n' "$name" "$rc" "$want" >&2
    cat "$scratch/result" >&2
    return 1
  fi
  printf 'PASS  %s\n' "$name"
}
expect 0 'isolated defaults'
expect 97 'missing work tree' GPUPV_WORK=
expect 97 'missing test data' GRD_TEST_DATA_DIR=
expect 97 'missing password' RDP_TEST_PASSWORD_FILE=
expect 97 'production port' GPUPV_TEST_PORT=3389
expect 97 'leading-zero production port' GPUPV_TEST_PORT=03389
expect 97 'out-of-range port' GPUPV_TEST_PORT=65536
expect 97 'non-numeric port' GPUPV_TEST_PORT=rdp
expect 97 'production data' GRD_TEST_DATA_DIR="$scratch/live"
expect 97 'default production data with XDG override' GRD_TEST_DATA_DIR="$scratch/home/.local/share"
expect 97 'symlink to production data' GRD_TEST_DATA_DIR="$scratch/alias"
expect 97 'symlink to production credential directory' GRD_TEST_DATA_DIR="$scratch/aliased-test"
expect 97 'symlink to production password' RDP_TEST_PASSWORD_FILE="$scratch/aliased-password"
expect 97 'password must be a regular file' RDP_TEST_PASSWORD_FILE="$scratch/test"
